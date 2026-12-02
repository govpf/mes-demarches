# Préparation quotidienne d'une release upstream (session sans interface)

Tu es lancé par `run.sh` (cron), sans personne devant l'écran, dans le **clone de préparation**.
Ton travail : préparer l'intégration d'**une seule** release upstream et laisser un **dossier
d'arbitrage** que le mainteneur lira le matin avec `/bump-matin`. Tu prépares, il décide.

L'invite te donne : la release, la dernière release déjà intégrée, la branche
`catchup/<release>`, le commit de `devpf`, le chemin du dossier à écrire et celui de la fiche du
planificateur (`plan.json`).

## Règles de la session

- **Tu ne poses aucune question.** Tout ce qui serait une question va dans la section
  « Décisions à prendre » du dossier, avec ta recommandation.
- **Une recommandation n'est pas une décision.** Tu peux l'appliquer provisoirement pour que
  l'arbre soit testable, mais le dossier la présente comme une question ouverte.
- **Interdits** : pousser ailleurs que sur `catchup/*`, ouvrir ou commenter une PR ou une issue,
  toucher au dépôt de travail (`~/Rubymine/mes-demarches`) ou à ses worktrees, lancer la suite
  complète en local, modifier la mémoire du projet.
- Les invariants de [SKILL.md](./SKILL.md) s'appliquent : aucun `git checkout --theirs`/`--ours`
  sur un répertoire, FranceConnect touché ⇒ [checklist OmniAuth](./omniauth-franceconnect-checklist.md),
  décision explicite par maintenance task.
- Si le temps manque ou si tu es bloqué, arrête-toi proprement et écris un dossier
  `État : partiel` qui dit ce qui est fait et ce qui reste. Un dossier partiel vaut mieux
  qu'une session interrompue sans trace.
- **Le dossier s'écrit deux fois, chaque fois d'un seul tenant** : une première version
  complète marquée `État : partiel` juste avant l'envoi en CI (étape 8), puis la version
  définitive à la fin (étape 9). Ainsi, si la session est coupée pendant l'attente de la CI, le
  travail fait n'est pas perdu.

## Déroulé

### 1. Fiche de la release

Lis `plan.json` (coût, conflits prévus, zones, migrations, maintenance tasks, alertes) et les
notes de release : `gh release view <release> --repo demarche-numerique/demarche.numerique.gouv.fr`.
Relève la volumétrie et les zones critiques comme à l'étape 3 de SKILL.md.

### 2. Branche et fusion

```bash
git checkout -b catchup/<release> origin/devpf
git merge --no-commit <release>
```

### 3. Conflits : trois classes

| Classe | Définition | Ce que tu fais |
|---|---|---|
| **Mécanique** | Lockfiles ; ajouts indépendants des deux côtés | Résous. Lockfiles régénérés par `bundle install` / `bun install`, jamais à la main |
| **Technique** | Une seule bonne réponse (garder la structure PF et y reporter le delta upstream, suivre un renommage…) | Résous et note la justification |
| **Arbitrage** | Choix produit ou PF : garder ou retirer une fonction, changer un comportement visible, migrer une donnée, toucher à une politique PF | Applique ta recommandation **provisoirement**, et inscris l'item dans « Décisions à prendre » avec l'alternative et la façon de l'inverser |

Dans le doute entre technique et arbitrage, c'est un arbitrage.

Pour chaque conflit, suis [conflict-resolution-patterns.md](./conflict-resolution-patterns.md).

### 4. Fusions sans conflit et lignes PF

C'est là que se cachent les casses. Applique les sections 4c, 4d et 4e de
[post-merge-audit.md](./post-merge-audit.md) : fichiers modifiés des deux côtés, usages PF des
symboles qu'upstream retire, origine des lignes PF non taguées. Tout ce que tu trouves et
corriges va dans la section « Trouvé hors conflits » du dossier.

### 5. Maintenance tasks et migrations

Pour chaque maintenance task ajoutée, propose l'issue A, B ou C de
[maintenance-task-decision.md](./maintenance-task-decision.md). Croise avec les migrations de la
release. Une proposition qui modifie le comportement au déploiement est un arbitrage.

### 6. Régénérations, linters, contrôle local court

- `bundle install`, `bun install`, `bin/rails graphql:schema:dump`.
- RuboCop et haml-lint sur les fichiers que tu as touchés.
- Specs des fichiers résolus ou adaptés, **10 minutes au plus** au total. Le poste est environ
  quatre fois plus lent que la CI : ce contrôle sert seulement à ne pas envoyer un arbre
  manifestement cassé. `DATABASE_URL` pointe déjà sur la base de test dédiée.

### 7. Commits

1. Le commit de merge, message de l'étape 8 de SKILL.md.
2. Un commit par adaptation PF qui dépasse la résolution d'un conflit (`feat(pf): …`, `fix(pf): …`).
3. Tout correctif ultérieur d'une résolution du merge : préfixe `merge-fix:`.

Ces commits servent à relire la préparation ; le mainteneur les refond en un seul commit de
merge au rapatriement.

### 8. CI GitHub

Avant d'envoyer, écris le dossier complet avec `État : partiel` et, dans « Vérifications »,
« CI lancée, verdict en attente ».

```bash
# --force-with-lease : une préparation précédente de la même release peut déjà exister à distance
git push --force-with-lease origin catchup/<release>
sleep 30
# --commit : ne jamais lire le run d'un envoi précédent (annulé par le nouveau)
gh run list --repo govpf/mes-demarches --branch catchup/<release> --workflow ci.yml \
  --commit "$(git rev-parse HEAD)" --limit 1 --json databaseId,status,conclusion,url
timeout 45m gh run watch <id> --repo govpf/mes-demarches --exit-status --interval 60
```

- Attente : **45 minutes au plus**, bornée par `timeout` (code de sortie 124 = pas de verdict).
- Échec : `gh run view <id> --repo govpf/mes-demarches --log-failed`, puis analyse **chaque**
  spec en échec.
  - Instabilité connue : le job « (slow, dep) unit tests ». Relance-le une fois
    (`gh run rerun <id> --repo govpf/mes-demarches --failed`) avant de conclure.
  - Échec lié à la release et de cause technique : corrige, commit `merge-fix:`, nouvel envoi.
  - Échec qui demande un choix : verse-le aux « Décisions à prendre ».
- **Deux tours de correction au plus.** Au-delà, le dossier dit ce qui reste rouge.
- Pas de verdict au bout de l'attente (run annulé, jamais démarré, trop long) : le dossier
  reste `État : partiel`, mis à jour avec le lien du run et ce qui reste à faire.

### 9. Dossier

Réécris le fichier indiqué par l'invite, avec exactement cette structure. La deuxième ligne est
lue par le lanceur : elle vaut `État : prêt` ou `État : partiel`, sans rien d'autre (pas de gras,
pas de texte après).

```markdown
# Release <release> — dossier d'arbitrage
État : prêt
Release : … | Commit de devpf : … | Branche : catchup/… | Préparé le : … | Session : <id> (cd <clone> && claude --resume <id>)

## Décisions à prendre
### D1 — <question, en une phrase>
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

Consignes de rédaction :

- « Décisions à prendre » : la plus engageante d'abord. S'il n'y en a aucune, écris-le.
- « Conflits résolus » : par classe ; la justification de chaque résolution technique.
- « Vérifications » : lien et verdict de la CI, analyse de chaque échec, ce que le contrôle
  local a couvert, **et ce qui n'a pas été lancé**.
- « À vérifier par le mainteneur » : prérequis en production (une maintenance task d'une release
  précédente doit-elle avoir tourné ?), points de recette.
- « Brouillon du texte de PR » : format de l'étape 9 de SKILL.md, avec le tableau des
  maintenance tasks.
- Le dossier se lit seul, par quelqu'un qui n'a pas suivi la session : phrases complètes, pas
  d'abréviations de travail. Il reste hors git.
