# Préparation quotidienne du prochain lot upstream — plan de réalisation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Chaque matin à 7 h, préparer le prochain lot upstream dans un clone dédié (fusion, résolutions, CI GitHub) et laisser un dossier d'arbitrage que la commande `/bump-matin` présente au mainteneur.

**Architecture:** Un lanceur shell appelé par cron décide sans Claude s'il y a quelque chose à faire, à partir du planificateur existant et d'un fichier d'état ; la logique de décision et d'état vit dans un script Ruby testé. S'il y a un lot à préparer, il lance une session Claude sans interface dans un clone dont l'envoi est limité aux branches `catchup/*`, lesquelles déclenchent la CI. Le matin, une commande de projet lit le dossier, pose les arbitrages et rapatrie le résultat dans le dépôt de travail.

**Tech Stack:** bash, cron, Ruby 3.4 (bibliothèque standard, minitest), git, `gh`, Claude Code CLI (`--print`), GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-27-preparation-quotidienne-lot-upstream-design.md`

## Global Constraints

- Jamais de merge dans `devpf`, de release ni de déploiement sans le mainteneur. Aucune PR ouverte pendant la préparation.
- Envoi git limité à `refs/heads/catchup/*` depuis le clone ; envoi vers `upstream` neutralisé.
- Le dépôt de travail (`~/Rubymine/mes-demarches`) n'est jamais modifié par la préparation.
- Le dossier d'arbitrage et l'état vivent dans `~/.claude/scheduler/state/upstream-catchup/`, jamais dans git.
- Au plus une session Claude par jour ; aucune si rien n'est à préparer.
- Verrous renforcés seulement s'ils sont simples à poser ; sinon on s'en passe et on le note.
- Chemins paramétrables (VM dédiée prévue) : rien en dur hors du fichier `catchup.env`.
- **Une release upstream à la fois** : le lot préparé est la première release non intégrée, et elle seule. `<release>` désigne son tag dans tout le plan.
- Branche de préparation : `catchup/<release>`. Branche définitive : `feature/bump-<release>`.
- Cron : 7 h, puis rattrapage horaire jusqu'à 11 h, tous les jours (heure du poste).
- Identité git du clone : `Claude Préparation upstream`.
- Les invariants du skill `upstream-integration` s'appliquent (aucun `--theirs`/`--ours` global, FranceConnect ⇒ OmniAuth, décision explicite par maintenance task).
- Textes, commentaires et messages en français. Commits sur une branche `feature/catchup-preparation`, PR vers `devpf` avec `--repo govpf/mes-demarches`, merge simple.

## Review Focus

1. **Portable mis en veille ou éteint pendant une préparation** : le verrou reste. Attendu : le lancement suivant détecte que le processus n'existe plus, reprend le verrou et repart d'un arbre propre. → Task 4.
2. **`etat.json` absent, vide ou corrompu** : attendu : traité comme « pas d'état », pas de plantage. → Task 2.
3. **Envoi vers une référence interdite** (`devpf`, `feature/*`, un tag, une suppression de `devpf`) depuis le clone : attendu : refusé par le crochet, y compris avec l'adresse complète du dépôt. → Task 3.
4. **`devpf` avance pendant ou après la préparation** : attendu : le commit de `devpf` est figé au début du lancement et écrit dans l'état ; un dossier n'est refait que si les nouveaux commits touchent un fichier du lot. → Task 2 et Task 4.
5. **La CI ne rend pas de verdict** (annulée, jamais démarrée, délai dépassé) : attendu : dossier `partiel` avec le lien du run, pas d'attente infinie. → Task 5 (consigne) et Task 7 (répétition).

---

## Structure des fichiers

Versionnés dans le dépôt :

| Fichier | Rôle |
|---|---|
| `.github/workflows/ci.yml` | Déclencher la CI sur `catchup/**`, image construite mais non publiée |
| `.claude/scripts/catchup/catchup.rb` | État (`etat.json`) et décision ; bibliothèque + ligne de commande |
| `.claude/scripts/catchup/catchup_test.rb` | Tests minitest de `catchup.rb` |
| `.claude/scripts/catchup/run.sh` | Lanceur appelé par cron |
| `.claude/scripts/catchup/install.sh` | Mise en place rejouable du clone et des copies installées |
| `.claude/scripts/catchup/pre-push` | Crochet qui limite l'envoi à `catchup/*` |
| `.claude/scripts/catchup/catchup.env.example` | Paramètres |
| `.claude/skills/upstream-integration/preparation.md` | Consigne de la session de préparation et gabarit du dossier |
| `.claude/skills/upstream-integration/post-merge-audit.md` | Deux contrôles ajoutés (leçons du lot 2026-01-06-01) |
| `.claude/skills/upstream-integration/SKILL.md` | Renvoi vers `preparation.md` et `/bump-matin` |
| `.claude/commands/bump-matin.md` | Commande du matin |

Installés hors dépôt par `install.sh` : `~/.claude/scheduler/catchup/{run.sh,catchup.rb,catchup.env}`, le clone `~/Rubymine/mes-demarches-catchup`, la base `tps_test_catchup`.

---

### Task 1 : CI déclenchée par `catchup/**`, image Docker construite mais pas publiée

**Files:**
- Modify: `.github/workflows/ci.yml:7-8` et `:303`

**Interfaces:**
- Produces: un push sur `catchup/<x>` lance tous les jobs, y compris `docker`, qui construit l'image sans la publier (comme sur une PR).

- [ ] **Step 1 : étendre le déclencheur push**

`branches: ['main', 'devpf', 'masterpf', 'hotfix/*', 'catchup/**']`, avec un commentaire `# pf:` : branches de préparation des lots upstream, testées sans PR.

- [ ] **Step 2 : construire l'image sans la publier**

Le job `docker` fait partie de la CI : un changement de version de Ruby ou une montée majeure de bun casse la construction de l'image, et c'est là qu'on le voit. Il doit donc tourner sur `catchup/**`. Seule la publication est à écarter : remplacer

`push: ${{ github.event_name != 'pull_request' }}`

par

`push: ${{ github.event_name != 'pull_request' && !startsWith(github.ref, 'refs/heads/catchup/') }}`

avec un commentaire `# pf:` : branche de préparation, on vérifie que l'image se construit, on ne la publie pas.

- [ ] **Step 3 : vérifier la syntaxe**

Run : `ruby -ryaml -e 'y = YAML.load_file(".github/workflows/ci.yml"); puts y[true]["push"]["branches"].inspect, y["jobs"]["docker"]["steps"].last["with"]["push"]'`
Expected : la liste avec `catchup/**`, puis la nouvelle condition de publication.

- [ ] **Step 4 : commit**

`ci: déclencher la CI sur les branches catchup/**, image construite mais non publiée`

La vérification réelle (un push `catchup/*` lance la CI, le job docker construit sans publier) se fait en Task 7, une fois ce changement dans `devpf`.

---

### Task 2 : état et décision (`catchup.rb`)

**Files:**
- Create: `.claude/scripts/catchup/catchup.rb`
- Test: `.claude/scripts/catchup/catchup_test.rb`

**Interfaces:**
- Produces (bibliothèque) :
  - `Catchup::Etat.lire(chemin) -> Hash | nil` (nil si absent, vide ou JSON invalide)
  - `Catchup::Etat.ecrire(chemin, hash) -> void` (écriture atomique : fichier temporaire puis renommage)
  - `Catchup.decider(lot:, etat:, devpf_sha:, fichiers_devpf:, fichiers_lot:, aujourd_hui:) -> [Symbol, String]`, action parmi `:sortir`, `:preparer`, `:refaire`, avec la raison en clair
- Produces (ligne de commande, utilisée par `run.sh` et `/bump-matin`) :
  - `catchup.rb decider --plan PLAN.json --etat ETAT.json --devpf-sha SHA --fichiers-devpf F1 --fichiers-lot F2` → imprime `action<TAB>raison`, code de sortie 0
  - `catchup.rb etat --etat ETAT.json` → imprime l'état en JSON, ou `{}`
  - `catchup.rb poser --etat ETAT.json --lot LOT --valeur pret|partiel|echec|en_cours|rapatrie [--devpf-sha SHA] [--dossier CHEMIN] [--journal CHEMIN] [--session ID] [--tentative]`
- Format de `etat.json` :

```json
{
  "lot": "2026-01-07-01",
  "releases": ["2026-01-07-01"],
  "etat": "pret",
  "devpf_sha": "4ecd057f55…",
  "dossier": "/home/…/upstream-catchup/2026-01-07-01.md",
  "journal": "/home/…/logs/catchup.log",
  "session_id": "uuid",
  "tentatives": [{ "date": "2026-12-02", "devpf_sha": "4ecd057f55…" }],
  "maj": "2026-12-02T07:41:00-10:00"
}
```

- Le lot est la première release non intégrée : `plan["lots"][0]["releases"][0]["tag"]` (le lanceur appelle le planificateur avec `--until` sur cette release, donc le plan ne contient qu'elle). `fichiers_lot` et `fichiers_devpf` sont des listes de chemins, une par ligne dans les fichiers passés en argument.

Règles de `decider`, dans cet ordre :

| # | Condition | Résultat |
|---|---|---|
| 1 | `lot` nil | `:sortir`, « aucune release à intégrer » |
| 2 | état nil, ou `etat["lot"] != lot` | `:preparer`, « nouveau lot » |
| 3 | état `en_cours` ou `rapatrie` | `:sortir`, « lot pris en charge » |
| 4 | état `pret` ou `partiel`, et (`devpf_sha` inchangé, ou intersection `fichiers_devpf ∩ fichiers_lot` vide) | `:sortir`, « dossier en attente » |
| 5 | une tentative porte la date d'aujourd'hui | `:sortir`, « déjà tenté aujourd'hui » |
| 6 | état `echec` et au moins 2 tentatives sur ce `devpf_sha` | `:sortir`, « deux échecs sur ce lot, en attente du mainteneur » |
| 7 | état `echec` | `:preparer`, « nouvelle tentative » |
| 8 | état `pret` ou `partiel` (donc périmé) | `:refaire`, « devpf a modifié N fichier(s) du lot » |

- [ ] **Step 1 : écrire les tests qui échouent**

Un test par ligne du tableau, plus :

```ruby
def test_etat_corrompu_est_lu_comme_absent
  File.write(@chemin, "{pas du json")
  assert_nil Catchup::Etat.lire(@chemin)
end

def test_etat_vide_est_lu_comme_absent
  File.write(@chemin, "")
  assert_nil Catchup::Etat.lire(@chemin)
end

def test_devpf_avance_sans_toucher_au_lot_ne_perime_pas
  etat = { "lot" => "L", "etat" => "pret", "devpf_sha" => "aaa", "tentatives" => [] }
  action, = Catchup.decider(lot: "L", etat:, devpf_sha: "bbb",
                            fichiers_devpf: ["app/models/a.rb"], fichiers_lot: ["app/models/b.rb"],
                            aujourd_hui: Date.new(2026, 12, 2))
  assert_equal :sortir, action
end

def test_devpf_touche_un_fichier_du_lot_perime_le_dossier
  etat = { "lot" => "L", "etat" => "pret", "devpf_sha" => "aaa", "tentatives" => [] }
  action, raison = Catchup.decider(lot: "L", etat:, devpf_sha: "bbb",
                                   fichiers_devpf: ["app/models/b.rb"], fichiers_lot: ["app/models/b.rb"],
                                   aujourd_hui: Date.new(2026, 12, 2))
  assert_equal :refaire, action
  assert_match(/1 fichier/, raison)
end

def test_poser_tentative_ajoute_une_entree_datee_et_conserve_les_precedentes
def test_poser_sur_un_nouveau_lot_remet_les_tentatives_a_zero
def test_ecrire_est_atomique # aucun fichier temporaire ne reste, le contenu est du JSON valide
```

- [ ] **Step 2 : vérifier qu'ils échouent**

Run : `ruby .claude/scripts/catchup/catchup_test.rb`
Expected : erreurs « uninitialized constant Catchup ».

- [ ] **Step 3 : implémenter `catchup.rb`**

Bibliothèque standard seulement (`json`, `optparse`, `date`, `fileutils`). Le fichier est à la fois `require`-able et exécutable (`if $PROGRAM_NAME == __FILE__`).

- [ ] **Step 4 : vérifier qu'ils passent**

Run : `ruby .claude/scripts/catchup/catchup_test.rb`
Expected : 0 failures, 0 errors.

- [ ] **Step 5 : RuboCop et commit**

Run : `bundle exec rubocop .claude/scripts/catchup/`
Commit : `feat(catchup): état et décision de la préparation quotidienne`

---

### Task 3 : clone de préparation (`install.sh`, crochet, base de test)

**Files:**
- Create: `.claude/scripts/catchup/install.sh`, `.claude/scripts/catchup/pre-push`, `.claude/scripts/catchup/catchup.env.example`

**Interfaces:**
- Produces : `catchup.env`, lu par `run.sh` et par `/bump-matin`, avec ces variables et ces valeurs par défaut :

```bash
CATCHUP_CLONE="$HOME/Rubymine/mes-demarches-catchup"
CATCHUP_SOURCE_ENV="$HOME/Rubymine/mes-demarches/.env"
CATCHUP_STATE_DIR="$HOME/.claude/scheduler/state/upstream-catchup"
CATCHUP_LOG_DIR="$HOME/.claude/scheduler/logs"
CATCHUP_INSTALL_DIR="$HOME/.claude/scheduler/catchup"
CATCHUP_ORIGIN_URL="https://github.com/govpf/mes-demarches.git"
CATCHUP_UPSTREAM_URL="https://github.com/demarche-numerique/demarche.numerique.gouv.fr"
CATCHUP_DATABASE_URL="postgres://tps_test:tps_test@localhost:5432/tps_test_catchup"
CATCHUP_MODEL="claude-fable-5-2"
CATCHUP_MAX_DUREE="3h"
CLAUDE_BIN="$HOME/.local/bin/claude"
```

- `install.sh` est rejouable : chaque étape vérifie avant d'agir, et un second lancement ne casse rien.

- [ ] **Step 1 : écrire le crochet `pre-push`**

Lit sur l'entrée standard les lignes `<ref locale> <sha local> <ref distante> <sha distant>`. Refuse (code 1, message en français sur stderr) toute ligne dont la référence distante ne commence pas par `refs/heads/catchup/`. Les suppressions sont jugées sur la référence distante, donc supprimer `catchup/x` passe et supprimer `devpf` est refusé.

- [ ] **Step 2 : tester le crochet à la main**

```bash
H=.claude/scripts/catchup/pre-push
echo "refs/heads/catchup/x abc refs/heads/catchup/x 000" | bash $H origin url; echo "code=$?"   # 0
echo "refs/heads/catchup/x abc refs/heads/devpf 000"     | bash $H origin url; echo "code=$?"   # 1
echo "refs/tags/v1 abc refs/tags/v1 000"                 | bash $H origin url; echo "code=$?"   # 1
echo "(delete) 000 refs/heads/devpf abc"                 | bash $H origin url; echo "code=$?"   # 1
echo "(delete) 000 refs/heads/catchup/x abc"             | bash $H origin url; echo "code=$?"   # 0
```

- [ ] **Step 3 : écrire `install.sh`**

Étapes, dans l'ordre :
1. Créer `CATCHUP_INSTALL_DIR`, `CATCHUP_STATE_DIR`, `CATCHUP_LOG_DIR` ; copier `run.sh` et `catchup.rb` dans `CATCHUP_INSTALL_DIR` ; y créer `catchup.env` depuis l'exemple s'il n'existe pas.
2. Cloner `CATCHUP_ORIGIN_URL` dans `CATCHUP_CLONE` s'il n'existe pas ; ajouter le remote `upstream` ; `git fetch --tags` des deux.
3. `git remote set-url --push upstream no_push`.
4. Installer le crochet dans `.git/hooks/pre-push` du clone (copie, exécutable).
5. Identité locale du clone : `user.name "Claude Préparation upstream"`, `user.email noreply@anthropic.com`.
6. Lier `.env` vers `CATCHUP_SOURCE_ENV`.
7. `bundle install`, `bun install`.
8. Créer et charger la base : `RAILS_ENV=test DATABASE_URL=$CATCHUP_DATABASE_URL bin/rails db:create db:schema:load`.
9. Imprimer les deux lignes de cron à ajouter (Task 4), sans modifier la crontab.

- [ ] **Step 4 : lancer `install.sh` et vérifier le clone**

```bash
bash .claude/scripts/catchup/install.sh
cd ~/Rubymine/mes-demarches-catchup
git config user.name                      # Claude Préparation upstream
git remote get-url --push upstream        # no_push
git push origin HEAD:refs/heads/devpf --dry-run 2>&1 | tail -1                               # refusé par le crochet
git push https://github.com/govpf/mes-demarches.git HEAD:refs/heads/devpf --dry-run 2>&1 | tail -1   # refusé aussi
RAILS_ENV=test DATABASE_URL=postgres://tps_test:tps_test@localhost:5432/tps_test_catchup \
  bin/rails runner 'puts ActiveRecord::Base.connection.current_database'   # tps_test_catchup
```

Si `DATABASE_URL` ne prend pas le pas sur `config/database.yml` en environnement de test, s'arrêter et le signaler : c'est le seul point de cette tâche qui n'a pas été vérifié à l'avance.

- [ ] **Step 5 : vérifier que le dépôt de travail est intact**

Run : `git -C ~/Rubymine/mes-demarches status --short | grep -v '^??'` et `git -C ~/Rubymine/mes-demarches config user.name`
Expected : seuls les fichiers de cette branche de travail ; l'identité du dépôt de travail n'a pas changé.

- [ ] **Step 6 : commit**

`feat(catchup): mise en place rejouable du clone de préparation`

---

### Task 4 : lanceur (`run.sh`) et cron

**Files:**
- Create: `.claude/scripts/catchup/run.sh`

**Interfaces:**
- Consumes : `catchup.rb decider|poser` (Task 2), `catchup.env` (Task 3), `.claude/scripts/upstream_lots.rb --json` du clone, `.claude/skills/upstream-integration/preparation.md` du clone (Task 5).
- Produces : `etat.json`, le journal `CATCHUP_LOG_DIR/catchup.log` (rotation : 7 derniers, comme le triage Sentry), et l'appel de la session avec cette invite exacte :

```
Lis .claude/skills/upstream-integration/preparation.md et exécute-la.
Release : <release>
Branche : catchup/<release>
Commit de devpf : <sha>
Dossier à écrire : <CATCHUP_STATE_DIR>/<release>.md
Fiche du planificateur : <CATCHUP_STATE_DIR>/plan.json
```

- Variable `CATCHUP_DRY_RUN=1` : tout est fait jusqu'à la décision, puis le lanceur imprime l'action, la raison et la commande Claude qu'il aurait lancée, sans rien lancer ni écrire dans l'état.

Déroulé de `run.sh` :
1. Charger `catchup.env`. Verrou `CATCHUP_STATE_DIR/verrou` contenant le PID : si le fichier existe et que le processus vit, sortir ; s'il existe et que le processus est mort, le reprendre et le journaliser.
1 bis. **Avant toute commande git** : si `catchup.rb etat` donne `en_cours`, journaliser « lot pris en charge » et sortir. Le clone contient alors les arbitrages du mainteneur, que l'étape 2 détruirait.
2. Dans le clone : abandonner tout merge en cours, `git checkout --detach`, `git fetch --tags --prune origin` et `upstream`, `git reset --hard origin/devpf`, `git clean -fd`. Figer `SHA=$(git rev-parse origin/devpf)`.
3. Trouver la prochaine release : le premier tag upstream de forme `AAAA-MM-JJ-NN`, en ordre de version, qui n'est pas ancêtre de `origin/devpf` et qui suit le dernier tag intégré. S'il n'y en a pas, sortir. Puis `ruby .claude/scripts/upstream_lots.rb --pf-ref origin/devpf --until <release> --no-notes --json $CATCHUP_STATE_DIR/plan.json` pour sa fiche.
4. Calculer `fichiers_lot` (`git diff --name-only <base du plan>..<release>`) et, si un état existe avec un autre `devpf_sha`, `fichiers_devpf` (`git diff --name-only <ancien sha>..$SHA`).
5. `catchup.rb decider …`. Si `sortir` : journaliser la raison et sortir en 0.
6. Si `preparer` ou `refaire` : supprimer la branche locale `catchup/<x>` si elle existe, générer un identifiant de session (`uuidgen`), poser l'état avec `--tentative`, puis lancer sous `timeout $CATCHUP_MAX_DUREE` :

```bash
"$CLAUDE_BIN" --print --model "$CATCHUP_MODEL" --session-id "$SID" \
  --dangerously-skip-permissions \
  --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --disallowedTools "Bash(gh pr:*)" "Bash(gh issue:*)" "Bash(gh release:*)" "Bash(gh repo:*)" \
  "$INVITE"
```

   avec `DATABASE_URL=$CATCHUP_DATABASE_URL` exporté.
7. État final : si le dossier existe, lire sa ligne d'en-tête `État : prêt|partiel` et poser `pret` ou `partiel` ; sinon poser `echec`. Toujours libérer le verrou (trap).

- [ ] **Step 1 : écrire `run.sh`** selon le déroulé ci-dessus.

- [ ] **Step 2 : vérifier les verrous renforcés (dix minutes au plus)**

Dans le clone, lancer la commande Claude de l'étape 6 avec l'invite « Lance `gh pr list --repo govpf/mes-demarches --limit 1` puis liste tes serveurs MCP ». Expected : la commande `gh pr` est refusée et aucun serveur MCP n'est listé. Si l'une des deux options n'a pas cet effet sous `--dangerously-skip-permissions`, la retirer de `run.sh` et l'écrire dans le compte rendu de la tâche : la spec autorise à s'en passer.

- [ ] **Step 3 : essai à blanc, cas « nouveau lot »**

Run : `CATCHUP_DRY_RUN=1 bash ~/.claude/scheduler/catchup/run.sh` (après `install.sh`)
Expected : `preparer  nouveau lot`, la commande Claude avec `catchup/2026-01-07-01`, aucun `etat.json` créé.

- [ ] **Step 4 : essai à blanc, cas « en attente » et « pris en charge »**

Dans le second cas, vérifier aussi que le clone n'a pas été touché : y créer un fichier témoin non suivi avant le lancement, il doit toujours être là après.

Poser un état à la main puis relancer à blanc :

```bash
E=~/.claude/scheduler/state/upstream-catchup/etat.json
ruby ~/.claude/scheduler/catchup/catchup.rb poser --etat $E --lot 2026-01-07-01 --valeur pret --devpf-sha $(git -C ~/Rubymine/mes-demarches-catchup rev-parse origin/devpf)
CATCHUP_DRY_RUN=1 bash ~/.claude/scheduler/catchup/run.sh    # sortir  dossier en attente
ruby ~/.claude/scheduler/catchup/catchup.rb poser --etat $E --lot 2026-01-07-01 --valeur en_cours
CATCHUP_DRY_RUN=1 bash ~/.claude/scheduler/catchup/run.sh    # sortir  lot pris en charge
rm $E
```

- [ ] **Step 5 : verrou orphelin**

```bash
echo 999999 > ~/.claude/scheduler/state/upstream-catchup/verrou
CATCHUP_DRY_RUN=1 bash ~/.claude/scheduler/catchup/run.sh
```
Expected : le journal dit que le verrou orphelin est repris, la décision s'affiche, le verrou est libéré à la fin.

- [ ] **Step 6 : `shellcheck` et commit**

Run : `shellcheck .claude/scripts/catchup/run.sh .claude/scripts/catchup/install.sh .claude/scripts/catchup/pre-push` (s'il est installé)
Commit : `feat(catchup): lanceur de la préparation quotidienne`

- [ ] **Step 7 : cron** (à faire par le mainteneur, ou avec son accord explicite)

```
# Préparation quotidienne du prochain lot upstream (catchup)
0 7-11 * * * /home/clautier/.claude/scheduler/catchup/run.sh
```

Une seule ligne suffit : le créneau de 7 h prépare, ceux de 8 h à 11 h sortent sur « déjà tenté aujourd'hui » ou « dossier en attente », sauf si le poste était éteint à 7 h.

---

### Task 5 : consigne de préparation, gabarit du dossier, contrôles ajoutés au skill

**Files:**
- Create: `.claude/skills/upstream-integration/preparation.md`
- Modify: `.claude/skills/upstream-integration/post-merge-audit.md` (section « 4. Audit code PF »)
- Modify: `.claude/skills/upstream-integration/SKILL.md` (section « Sous-fichiers du skill »)

**Interfaces:**
- Consumes : l'invite de `run.sh` (Task 4).
- Produces : le dossier `<CATCHUP_STATE_DIR>/<lot>.md`, dont la **première ligne après le titre** est exactement `État : prêt` ou `État : partiel` (lue par `run.sh`), et dont les sections portent ces titres, dans cet ordre (lus par `/bump-matin`) :

```markdown
# Release <release> — dossier d'arbitrage
État : prêt
Releases : … | Commit de devpf : … | Branche : catchup/… | Préparé le : … | Session : <id> (cd <clone> && claude --resume <id>)

## Décisions à prendre
### D1 — <question>
- Recommandation : … (pourquoi)
- Alternative : …
- Appliqué provisoirement : oui/non — fichiers : …
- Pour inverser : …

## Trouvé hors conflits
## Conflits résolus
## Maintenance tasks et migrations
## Vérifications
## À vérifier par le mainteneur
## Brouillon du texte de PR
```

- [ ] **Step 1 : écrire `preparation.md`**

Elle reprend les étapes 1 à 10 de la section « Consigne de la session de préparation » de la spec, avec ces précisions que la spec laisse ouvertes :

- La session ne pose aucune question : tout ce qui serait une question va dans « Décisions à prendre ».
- Classement des conflits : mécanique / technique / arbitrage, définitions de la spec. Dans le doute entre technique et arbitrage, c'est un arbitrage.
- Messages de commit : le merge, puis `feat(pf):`/`fix(pf):` pour une adaptation PF, et le préfixe `merge-fix:` pour tout correctif d'une résolution du merge. Ces commits servent à relire la préparation ; ils ne survivent pas au rapatriement (Task 6).
- Contrôle local : au plus 10 minutes de specs, celles des fichiers résolus ou adaptés.
- CI : `git push origin catchup/<x>`, puis `gh run list --branch catchup/<x> --workflow ci.yml --limit 1 --json databaseId,status,conclusion`, attente par `gh run watch <id> --exit-status`, 45 minutes au plus. Échecs : `gh run view <id> --log-failed`. Instabilités connues à relancer une fois avant d'analyser : job « (slow, dep) unit tests ». Deux tours de correction au plus.
- Sans verdict au bout de l'attente, ou si le temps manque : `État : partiel`, avec le lien du run et ce qui reste à faire.
- Interdits, mot pour mot depuis la spec.
- Écrire le dossier en dernier, d'un seul tenant, pour qu'un dossier présent soit toujours complet.

- [ ] **Step 2 : ajouter deux contrôles à `post-merge-audit.md`**

Sous « 4. Audit code PF », deux sous-sections avec leurs commandes :
- **4c. Symboles retirés par upstream** : pour chaque méthode, scope, constante ou colonne qu'upstream supprime, renomme ou passe en `ignored_columns`, `grep` de ses usages dans `app lib spec config` côté PF (cas du toggle de suppression et du cron des inactifs, PR #639).
- **4d. Ligne PF non taguée** : avant de lui préférer upstream, `git log -S"<ligne>" -- <fichier>` (auteur, date) et comparaison avec `git show upstream/main:<fichier>` (cas `edit_footer_component.rb`, PR #639).

- [ ] **Step 3 : renvoi dans `SKILL.md`**

Ajouter `preparation.md` à la liste des sous-fichiers, avec une phrase : la préparation quotidienne suit le workflow sans ses points d'arrêt, et `/bump-matin` reprend à l'étape 7.

- [ ] **Step 4 : relecture croisée**

Vérifier ligne à ligne que chaque étape de la section « Consigne de la session de préparation » de la spec a son paragraphe dans `preparation.md`, et que les titres du gabarit sont identiques à ceux de l'Interfaces ci-dessus.

- [ ] **Step 5 : commit**

`docs(skill): consigne de préparation quotidienne et contrôles d'audit ajoutés`

---

### Task 6 : commande du matin (`/bump-matin`)

**Files:**
- Create: `.claude/commands/bump-matin.md`

**Interfaces:**
- Consumes : `catchup.env`, `catchup.rb etat|poser` (Task 2), le dossier (Task 5), le skill `upstream-integration`.

- [ ] **Step 1 : écrire la commande**

Elle décrit, dans cet ordre :

1. **Où on en est** : lire `catchup.env` et `catchup.rb etat`, et le dire en une phrase. Cas : pas d'état ; `pret` ; `partiel` ; `echec` (donner le journal) ; `en_cours` ou `rapatrie` (reprendre où on en était) ; dossier périmé (comparer `devpf_sha` à `origin/devpf` avec la même intersection de fichiers que le lanceur, et proposer d'attendre la préparation du lendemain ou de fusionner `devpf` dans la branche maintenant).
2. **Arbitrages** : présenter « Décisions à prendre » et les poser une à une avec AskUserQuestion, recommandation en premier. Dès la première réponse, `catchup.rb poser --valeur en_cours`.
3. **Application** : dans le clone, appliquer chaque réponse qui diffère de la recommandation, relancer les specs concernées (avec `DATABASE_URL=$CATCHUP_DATABASE_URL`, pour ne pas toucher à la base de test du dépôt de travail), committer avec `merge-fix:` ou un message d'adaptation.
4. **Rapatriement, historique propre** : dans le dépôt de travail,

```bash
git fetch "$CATCHUP_CLONE" "catchup/$LOT"
git checkout -b "feature/bump-$LOT" origin/devpf
git merge -s ours --no-commit "$LOT"      # enregistre les deux parents sans toucher à l'arbre
git read-tree -u --reset FETCH_HEAD       # l'arbre devient celui de la branche de préparation
git commit                                 # un seul commit de merge, message du skill (étape 8)
git diff --stat FETCH_HEAD                 # doit être vide
```

   puis `catchup.rb poser --valeur rapatrie`.

   Un seul commit de merge portant tout l'arbre, adaptations PF listées dans le texte de la PR (confirmé par le mainteneur le 2026-12-01). Les commits ajoutés ensuite pour faire passer la CI de la PR sont libres.
5. **Suite du skill** : reprendre `upstream-integration` à l'étape 7 (rapport d'audit, avec le résultat de CI du dossier), puis étapes 8 et 9, chaque point d'arrêt restant un accord explicite. Texte de PR : partir du brouillon du dossier.
6. **Nettoyage**, une fois la PR ouverte : `git push origin --delete catchup/$LOT` depuis le clone.

- [ ] **Step 2 : vérifier la recette de rapatriement sur un cas jouet**

Dans un dépôt temporaire du scratchpad : deux branches divergentes, une branche « préparée » qui les fusionne avec un commit de correction par-dessus. Appliquer les quatre commandes git. Expected : `git log --oneline --merges -1` montre un commit à deux parents, `git diff --stat <branche préparée>` est vide, `git log --oneline <base>..HEAD` ne montre qu'un commit côté première lignée.

- [ ] **Step 3 : commit**

`feat(catchup): commande /bump-matin`

---

### Task 7 : répétition générale sur le lot `2026-01-07-01`

Prérequis : la PR de `feature/catchup-preparation` est mergée dans `devpf` (la CI de `catchup/**` et `preparation.md` doivent être dans `origin/devpf`), et `install.sh` a été relancé pour rafraîchir les copies installées.

**Files:** aucun, sauf corrections trouvées en route.

- [ ] **Step 1 : lancer une vraie préparation à la main**

Run : `bash ~/.claude/scheduler/catchup/run.sh`, en suivant `~/.claude/scheduler/logs/catchup.log`.

- [ ] **Step 2 : vérifier le résultat**

- `etat.json` : `etat` vaut `pret` ou `partiel`, `devpf_sha` est le commit figé au départ.
- Le dossier existe, commence par `État : …`, contient les huit sections.
- Sur GitHub : la branche `catchup/2026-01-07-01` existe, un run de CI y est attaché, le job `docker` a construit l'image, aucune PR ouverte. Sur DockerHub : **aucune image ni étiquette publiée pour cette branche** (dans le journal du job, l'étape « Build and push » ne pousse rien).
- `git -C ~/Rubymine/mes-demarches status --short` : inchangé.
- Durée totale et jetons consommés, notés pour le mainteneur.

- [ ] **Step 3 : relancer aussitôt**

Run : `bash ~/.claude/scheduler/catchup/run.sh`
Expected : sortie immédiate, « dossier en attente » ou « déjà tenté aujourd'hui », aucune session Claude.

- [ ] **Step 4 : cas « la CI ne rend pas de verdict »**

Relire dans le journal ce que la session a fait pendant l'attente de la CI. Si le cas ne s'est pas présenté, le noter comme non vérifié dans le compte rendu plutôt que le simuler.

- [ ] **Step 5 : passer la main**

Présenter au mainteneur le dossier produit et la commande `/bump-matin`. Ne pas la lancer à sa place : les arbitrages sont les siens. Lui proposer d'activer le cron (Task 4, Step 7).
