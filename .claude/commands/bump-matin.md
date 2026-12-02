# Reprendre la release upstream préparée (catchup)

Tu reprends, avec le mainteneur, la release upstream préparée par `.claude/scripts/catchup/run.sh`.
La préparation a fusionné, résolu ce qui pouvait l'être, lancé la CI et écrit un **dossier
d'arbitrage**. Ton rôle : présenter ce dossier, obtenir les décisions, puis mener l'intégration
jusqu'à la PR en suivant le skill `upstream-integration`.

Règles :

- Les arbitrages sont ceux du mainteneur. Une recommandation appliquée provisoirement par la
  préparation n'est pas une décision : tu la poses comme une question.
- Rien n'est poussé vers `feature/*`, aucune PR n'est ouverte et rien n'est mergé sans son
  accord explicite à ce moment-là.
- Le dossier reste hors git : n'en copie pas le contenu dans le dépôt.
- **Tu ne modifies jamais les fichiers en cours du dépôt de travail** : le rapatriement se fait
  dans un worktree dédié (étape 4).
- Les variables `$CATCHUP_*` ne survivent pas d'un appel shell à l'autre : commence chaque bloc
  par `source ~/.claude/scheduler/catchup/catchup.env`.

## 1. Où en est-on

```bash
source ~/.claude/scheduler/catchup/catchup.env
# Une préparation tourne-t-elle en ce moment ? (le lanceur tient ce verrou pendant toute la session)
flock -n "$CATCHUP_STATE_DIR/verrou" true && echo "aucune préparation en cours" || echo "PRÉPARATION EN COURS"
ruby "$CATCHUP_INSTALL_DIR/catchup.rb" etat --etat "$CATCHUP_STATE_DIR/etat.json"
tail -5 "$CATCHUP_LOG_DIR/catchup.log"
git -C "$CATCHUP_CLONE" fetch --quiet origin
git -C "$CATCHUP_CLONE" merge-base --is-ancestor "<lot de l'état>" origin/devpf && echo "release déjà dans devpf"
```

**Si une préparation est en cours** : dis-le, avec l'heure de lancement lue dans le journal, et
arrête-toi là. Ne touche ni au clone ni à l'état ; le dossier arrivera à la fin de la session.

**Si la release de l'état est déjà dans `devpf`** : ce lot est terminé, il n'y a rien à
reprendre. La préparation suivante partira sur la release d'après.

Sinon, dis en une phrase où on en est, puis agis selon l'état :

| État | Ce que tu fais |
|---|---|
| `{}` (pas d'état) | Rien n'a été préparé. Donne la dernière ligne du journal et propose de lancer `run.sh` à la main. |
| `preparation` (sans préparation en cours) | La session a été interrompue (poste éteint, durée dépassée). Donne la fin de `catchup-session.log`. Elle sera retentée le lendemain ; ne relance rien sans accord. |
| `pret` | Vérifie la fraîcheur (ci-dessous), puis passe à l'étape 2. |
| `partiel` | Lis le dossier, dis ce qui est fait et ce qui reste, puis propose de terminer ensemble maintenant ou de laisser en attente. |
| `echec` | Donne le nombre de tentatives et la fin de `catchup-session.log`. Ne relance rien sans accord. |
| `en_cours` | Des arbitrages ont déjà commencé : reprends où ils en étaient (le clone contient les réponses déjà appliquées). |
| `rapatrie` | La branche `feature/bump-<release>` existe dans son worktree : reprends le skill là où il en était (push, PR, CI). |

**Fraîcheur d'un dossier `pret` ou `partiel`** : si `devpf_sha` de l'état n'est plus le commit
d'`origin/devpf`,

```bash
source ~/.claude/scheduler/catchup/catchup.env
comm -12 <(git -C "$CATCHUP_CLONE" diff --name-only <devpf_sha> origin/devpf | sort) \
         <(sort "$CATCHUP_STATE_DIR/fichiers_lot.txt")
```

- Aucun fichier commun : le dossier reste valable. `devpf` sera fusionné dans la branche de
  préparation à l'étape 3.
- Des fichiers communs : le dossier est **périmé** sur ces fichiers. Dis lesquels, et propose
  soit d'attendre la préparation du lendemain, soit de le traiter maintenant en fusionnant
  `devpf` dans la branche et en relisant ces fichiers.

## 2. Prise en charge, puis arbitrages

**Avant toute écriture dans le clone, et avant la première question**, marque le lot comme pris
en charge. C'est ce qui empêche le lanceur (qui repasse toutes les heures de 7 h à 11 h) de
remettre le clone à zéro pendant que vous travaillez :

```bash
source ~/.claude/scheduler/catchup/catchup.env
ruby "$CATCHUP_INSTALL_DIR/catchup.rb" poser --etat "$CATCHUP_STATE_DIR/etat.json" --lot <release> --valeur en_cours
```

Fais-le aussi pour un dossier `partiel` qu'on termine ensemble, et pour un dossier sans aucune
décision à prendre.

Lis ensuite le dossier (`dossier` dans l'état). Résume en quelques lignes : la release, le
verdict de la CI, ce qui a été trouvé hors conflits. Puis pose les « Décisions à prendre »
**une à une** avec AskUserQuestion, la recommandation de la préparation en premier, en disant
ce qui a été appliqué provisoirement.

## 3. Application dans le clone

Travaille dans `$CATCHUP_CLONE`, sur la branche `catchup/<release>`.

- **Toujours** : `git fetch origin && git merge origin/devpf` (sans effet si `devpf` n'a pas
  bougé). Le rapatriement refuse une branche qui ne contient pas le `devpf` du moment.
- Pour chaque réponse qui diffère de la recommandation : applique-la, commit `merge-fix: …` ou
  message d'adaptation PF.
- Relance les specs concernées **avec la base dédiée** :
  `DATABASE_URL="$CATCHUP_DATABASE_URL" bundle exec rspec <specs>`.
- Si les changements sont substantiels, renvoie la branche
  (`git push --force-with-lease origin catchup/<release>`) pour un nouveau passage de CI avant
  d'aller plus loin ; sinon la CI de la PR fera foi.

## 4. Rapatriement, dans un worktree dédié

L'historique publié ne garde pas les tâtonnements : **un seul commit de merge**, dont l'arbre
est celui de la branche de préparation. Chaque garde ci-dessous est un arrêt : si elle échoue,
ne continue pas, explique pourquoi.

```bash
source ~/.claude/scheduler/catchup/catchup.env
REL="<release>"
TRAVAIL="$(git rev-parse --show-toplevel)"          # le dépôt de travail, jamais modifié sur place
WT="$TRAVAIL/../mes-demarches-bump-$REL"
REF="refs/catchup/$REL"                             # référence nommée : FETCH_HEAD peut être écrasé par n'importe quel fetch

git fetch origin
git fetch upstream tag "$REL"
git fetch "$CATCHUP_CLONE" "+catchup/$REL:$REF"

# Garde 1 : on a bien rapatrié le commit que porte le clone
[ "$(git rev-parse "$REF")" = "$(git -C "$CATCHUP_CLONE" rev-parse "catchup/$REL")" ] || echo "ARRÊT : référence rapatriée différente de celle du clone"

# Garde 2 : la branche préparée contient tout le devpf du moment. Sinon le commit de merge
# annulerait en silence les commits arrivés dans devpf depuis la préparation.
git merge-base --is-ancestor origin/devpf "$REF" || echo "ARRÊT : devpf a avancé — refaire l'étape 3 (git merge origin/devpf dans le clone)"

git worktree add -b "feature/bump-$REL" "$WT" origin/devpf
cd "$WT"
git config user.name; git config user.email          # montre au mainteneur qui signera le commit public
git merge -s ours --no-commit "$REL"                 # enregistre les deux parents sans toucher à l'arbre
git read-tree -u --reset "$REF"                      # l'arbre devient celui de la branche de préparation
git commit                                            # message de l'étape 8 du skill

# Contrôles : tous doivent passer
[ -z "$(git diff --stat "$REF")" ] && echo "arbre identique à la branche préparée"
[ "$(git log -1 --format=%p | wc -w)" = 2 ] && echo "commit de merge à deux parents"
git merge-base --is-ancestor "$REL" HEAD && echo "tag upstream intégré"
git merge-base --is-ancestor origin/devpf HEAD && echo "devpf du moment contenu"
```

Si l'identité affichée n'est pas celle que le mainteneur veut voir dans l'historique public,
demande-lui avant `git commit`.

Puis :

```bash
source ~/.claude/scheduler/catchup/catchup.env
ruby "$CATCHUP_INSTALL_DIR/catchup.rb" poser --etat "$CATCHUP_STATE_DIR/etat.json" --lot <release> --valeur rapatrie
```

Tout correctif ultérieur se fait dans ce worktree, plus dans le clone.

## 5. Suite du skill

Reprends `upstream-integration` à l'**étape 7** (rapport d'audit), en t'appuyant sur les
sections « Vérifications » et « À vérifier par le mainteneur » du dossier, puis les étapes 8 et
9 avec leurs points d'arrêt : accord avant `git push`, accord avant `gh pr create`.

- PR vers `devpf`, avec `--repo govpf/mes-demarches`.
- Texte de PR : pars du « Brouillon du texte de PR » du dossier et mets-le à jour avec les
  arbitrages réellement rendus. Les adaptations PF y sont listées, puisqu'elles ne sont plus des
  commits séparés.
- Après la PR, des commits supplémentaires pour faire passer la CI sont libres.

## 6. Nettoyage

Une fois la PR ouverte, supprime la branche de préparation, à distance et dans le clone :

```bash
source ~/.claude/scheduler/catchup/catchup.env
git -C "$CATCHUP_CLONE" push origin --delete "catchup/<release>"
git -C "$CATCHUP_CLONE" checkout --quiet --detach origin/devpf
git -C "$CATCHUP_CLONE" branch -D "catchup/<release>"
git update-ref -d "refs/catchup/<release>"
```

Le worktree `mes-demarches-bump-<release>` se supprime après le merge de la PR
(`git worktree remove`). L'état `rapatrie` s'efface de lui-même : dès que la release est dans
`devpf`, la préparation suivante part sur la release d'après.
