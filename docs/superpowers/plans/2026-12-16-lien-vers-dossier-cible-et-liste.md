# Champ « Lien vers un autre dossier » : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** refuser l'auto-référence, laisser l'administrateur désigner les démarches attendues, proposer à l'usager ses dossiers, et fournir un lien prérempli pour les e-mails.

**Architecture:** trois PR vers `devpf`. La validation et la recherche des dossiers vivent dans `Champs::DossierLinkChamp` ; le choix liste / saisie libre, qui dépend de la personne connectée, vit dans `EditableChamp::DossierLinkComponent`. Les options et le comparatif de révisions reprennent upstream #12732.

**Tech Stack:** Rails 7.2, ViewComponent (HAML), React `ComboBox/MultiComboBox` côté éditeur, RSpec, Capybara.

**Spec:** `docs/superpowers/specs/2026-12-16-lien-vers-dossier-cible-et-liste-design.md`

## Global Constraints

- Noms d'options identiques à upstream : `procedures_limit` (`"1"` / `"0"`), `dossier_link_procedure_ids` (tableau d'entiers).
- Tout écart avec upstream porte un commentaire `# pf:` (`-# pf:` en HAML).
- Textes d'interface et specs d'interface : apostrophe « ’ », jamais « ' ».
- La validation ne dépend jamais du compte : un dossier d'un autre compte n'est jamais une erreur.
- La liste ne montre que les dossiers de la personne connectée, et seulement si elle est titulaire du dossier.
- En local, lancer uniquement les specs ciblées ; la suite complète passe par la CI. Specs système : préfixe `NO_HEADLESS=`.
- Dépôt public : uniquement des chiffres agrégés, sans nom de démarche, dans les commits et les descriptions de PR.
- PR : `gh pr create --repo govpf/mes-demarches --base devpf`, fusion par merge simple. Pousser et ouvrir une PR seulement avec l'accord de l'utilisateur.

## Branches

| PR | Branche | Base | Tâches |
|---|---|---|---|
| 1 | `fix/lien-dossier-auto-reference` | `origin/devpf` | 1 |
| 2 | `feature/lien-dossier-demarches-cibles` | branche de la PR 1, ou `devpf` si elle est fusionnée | 2 à 6 |
| 3 | `feature/lien-dossier-prerempli-email` | `origin/devpf` | 7 |

Travailler dans un worktree par branche ; y lier `.env` et `node_modules` depuis le dépôt principal pour les specs système. La spec et ce plan sont ajoutés au premier commit de la PR 1.

## Review Focus

1. Deux champs dans un bloc répétable, l'un sur « Autre numéro » et l'autre sur un dossier de la liste : chacun garde son état (tâche 5).
2. Le dossier choisi est ensuite mis à la corbeille : le numéro reste affiché sous « Autre numéro », il ne disparaît pas (tâche 5).
3. Saisie « 12345 abc » avec une cible : refusée, pas interprétée comme 12345 (tâche 4).
4. Cible ajoutée alors qu'un dossier déposé cite une autre démarche : l'usager peut déposer d'autres modifications sans toucher au lien, comme pour l'auto-référence (tâche 4).
5. Démarche cible supprimée depuis : le message d'erreur garde son libellé et la page s'affiche (tâche 4).

---

## PR 1

### Task 1: Refuser l'auto-référence

**Files:**
- Modify: `app/models/champs/dossier_link_champ.rb`
- Modify: `app/components/dsfr/input_status_message_component.rb` (le résumé du dossier y est affiché depuis le lot 2026-01-14-01)
- Modify: `config/locales/models/champs/dossier_link_champ/{fr,en}.yml`
- Test: `spec/models/champs/dossier_link_champ_spec.rb`, `spec/components/input_status_message_component_spec.rb`

**Interfaces:**
- Produces: `Champs::DossierLinkChamp#self_reference? -> Boolean` (publique) ; erreur `:self_reference` sur `:value`.

- [ ] **Step 1: Écrire les specs en échec**

Modèle, dans `describe 'validation'` :

```ruby
context 'when the value is the number of its own dossier' do
  let(:value) { dossier.id.to_s }
  it do
    is_expected.to be_falsey
    expect(champ.errors.map(&:type)).to eq([:self_reference])
  end
end
```

Ajouter le même cas pour une annotation (`types_de_champ_private`, contexte `:champs_private_value`), pour un champ dans une répétition, et vérifier que `champ.valid?(:prefill)` est faux.

Composant, dans `context 'with dossier_link champs'` : avec un dossier `:en_construction` qui se cite lui-même, aucun `.fr-message--info`.

- [ ] **Step 2: Vérifier l'échec**

Run: `bundle exec rspec spec/models/champs/dossier_link_champ_spec.rb spec/components/input_status_message_component_spec.rb`
Expected: FAIL sur les nouveaux cas d'auto-référence.

- [ ] **Step 3: Implémenter**

`self_reference?` compare `value.to_i` à `dossier_id`. Nouvelle validation, même condition que `dossier_exists`. `InputStatusMessageComponent#statut_message` n'affiche pas le résumé si `@champ.self_reference?`. Textes exacts :

- fr : `self_reference: "Ce numéro est celui du dossier que vous êtes en train de remplir. Indiquez le numéro d’un autre dossier."`
- en : `self_reference: "This is the number of the file you are filling in. Enter the number of another file."`

- [ ] **Step 4: Vérifier le succès**

Run: la commande de l'étape 2, plus `bundle exec rspec spec/models/prefill_champs_spec.rb` et `bundle exec rubocop` sur les fichiers modifiés.
Expected: PASS, aucune offense.

- [ ] **Step 5: Commit**

```bash
git commit -m "fix(dossier_link): refuser qu'un dossier se cite lui-même"
```

---

## PR 2

### Task 2: Options du type de champ

**Files:**
- Modify: `app/models/type_de_champ.rb` (`store_accessor :options`, méthodes près de `positive_number?`, `OPTS_BY_TYPE`)
- Modify: `app/controllers/administrateurs/types_de_champ_controller.rb` (`type_de_champ_update_params`)
- Test: `spec/models/type_de_champ_spec.rb`, `spec/controllers/administrateurs/types_de_champ_controller_spec.rb`

**Interfaces:**
- Produces: `procedures_limit?`, `dossier_link_procedure_ids -> Array<Integer>`, `dossier_link_procedure_ids=(value)`, `dossier_link_limited? -> Boolean` (option active **et** au moins une démarche).

- [ ] **Step 1: Écrire les specs en échec**

```ruby
describe 'dossier_link options' do
  let(:tdc) { build(:type_de_champ_dossier_link, procedures_limit: '1', dossier_link_procedure_ids: ['', '12', '12', '7']) }

  it { expect(tdc.dossier_link_procedure_ids).to eq([12, 7]) }
  it { expect(tdc.dossier_link_limited?).to be(true) }
  it { expect(build(:type_de_champ_dossier_link, procedures_limit: '1').dossier_link_limited?).to be(false) }
  it { expect(build(:type_de_champ_dossier_link, dossier_link_procedure_ids: [12]).dossier_link_limited?).to be(false) }
  it 'survives publication' do
    expect(tdc.clean_options.keys).to contain_exactly('procedures_limit', 'dossier_link_procedure_ids')
  end
end
```

Contrôleur : un `patch :update` avec `procedures_limit: '1', dossier_link_procedure_ids: ['', target.id.to_s]` enregistre `[target.id]`.

- [ ] **Step 2: Vérifier l'échec** : `bundle exec rspec spec/models/type_de_champ_spec.rb spec/controllers/administrateurs/types_de_champ_controller_spec.rb`, FAIL (méthode inconnue).
- [ ] **Step 3: Implémenter** en reprenant `git show d0fcb76479 f67f3265e0`, plus `dossier_link_limited?` marquée `# pf:`.
- [ ] **Step 4: Vérifier le succès** : même commande, PASS.
- [ ] **Step 5: Commit** : `git commit -m "feat(dossier_link): options de limitation à certaines démarches (upstream #12732)"`

### Task 3: Éditeur et comparatif des révisions

**Files:**
- Modify: `app/components/types_de_champ_editor/champ_component/champ_component.html.haml` (après le bloc `visa?`)
- Create: `app/components/types_de_champ_editor/dossier_link_champ_component.rb` et `dossier_link_champ_component/dossier_link_champ_component.html.haml`
- Modify: `app/models/procedure_revision.rb` (après `elsif to_type_de_champ.formule?`)
- Modify: `app/components/procedure/revision_changes_component/revision_changes_component.{html.haml,fr.yml}`
- Test: `spec/components/types_de_champ_editor/dossier_link_champ_component_spec.rb`, `spec/models/procedure_revision_spec.rb`, `spec/components/types_de_champ_editor/champ_component_spec.rb`

**Interfaces:**
- Consumes: options de la tâche 2.
- Produces: `TypesDeChampEditor::DossierLinkChampComponent.new(procedures:, type_de_champ:, form:, procedure:)`, avec `items -> Array<[String, String]>` (`["N° 12 - Libellé", "12"]`).

- [ ] **Step 1: Écrire les specs en échec**

```ruby
it 'lists the administrateur procedures' do
  expect(component.items).to include(["N° #{mine.id} - #{mine.libelle}", mine.id.to_s])
end
it 'keeps an already selected procedure of another administrateur' do
  expect(component.items).to include(["N° #{foreign.id} - #{foreign.libelle}", foreign.id.to_s])
end
it 'does not list other procedures of another administrateur' do
  expect(component.items.map(&:last)).not_to include(unrelated.id.to_s)
end
```

Comparatif (publier, puis modifier le brouillon) : le diff contient un `UpdateChamp` d'attribut `:procedures_limit` et un d'attribut `:dossier_link_procedure_ids`, dont `to` vaut `[{ id: target.id, libelle: target.libelle }]`.
Éditeur : le sélecteur est absent option décochée, présent option cochée.

- [ ] **Step 2: Vérifier l'échec** : lancer les trois fichiers, FAIL.
- [ ] **Step 3: Implémenter** depuis `git show c755110da5 d5c249bf3c`, avec ces écarts `# pf:` :
  - liste à plat `items:` au lieu de `sections:`, avec `value_separator: false` ;
  - démarches déjà choisies ajoutées à celles de l'administrateur ;
  - clés de traduction ajoutées sous `public` **et** `private` ;
  - texte d'information : « Les dossiers déposés par l’usager dans ces démarches lui seront proposés. Il pourra aussi saisir le numéro d’un dossier déposé par une autre personne. »
- [ ] **Step 4: Vérifier le succès** : mêmes fichiers, PASS.
- [ ] **Step 5: Commit** : `git commit -m "feat(dossier_link): choix des démarches cibles dans l'éditeur (upstream #12732)"`

### Task 4: Contrôles de la cible

**Files:**
- Modify: `app/models/champs/dossier_link_champ.rb`, `config/locales/models/champs/dossier_link_champ/{fr,en}.yml`
- Test: `spec/models/champs/dossier_link_champ_spec.rb`, `spec/controllers/users/commencer_controller_spec.rb`

**Interfaces:**
- Consumes: `dossier_link_limited?`, `self_reference?`.
- Produces: `linkable_procedures -> Array<Procedure>` (ordre de l'administrateur, démarches supprimées comprises) ; `linked_dossier -> Dossier | nil` ; erreurs `:brouillon_not_allowed` et `:not_in_allowed_procedures`.

- [ ] **Step 1: Écrire les specs en échec**, champ limité à `cible` :

| Valeur | `errors.map(&:type)` |
|---|---|
| dossier déposé dans la cible, même compte | `[]` |
| dossier déposé dans la cible, **autre compte** | `[]` (commenter : `# pf: signale l'arrivée de la règle stricte d'upstream`) |
| dossier déposé dans une autre démarche | `[:not_in_allowed_procedures]` |
| brouillon dans la cible | `[:brouillon_not_allowed]` |
| numéro inexistant, ou `"#{dossier_cible.id} abc"` | `[:not_found]` |
| son propre numéro | `[:self_reference]` |

Autres cas :
- sans cible, dossier d'une autre démarche ou brouillon : `[]` ;
- annotation privée citant une autre démarche : `[:not_in_allowed_procedures]` ;
- cible supprimée (`discard!`) : le message contient encore son libellé ;
- `submit_en_construction` avec un lien hors cible déjà déposé et non modifié : accepté (même forme que la spec de la PR 1) ;
- `get :commencer`, sans être connecté, avec `"champ_#{tdc.to_typed_id_for_query}" => dossier_cible.id.to_s` : le dossier créé n'a pas de titulaire et le champ garde la valeur.

- [ ] **Step 2: Vérifier l'échec** : `bundle exec rspec spec/models/champs/dossier_link_champ_spec.rb spec/controllers/users/commencer_controller_spec.rb`, FAIL.
- [ ] **Step 3: Implémenter.** Une seule erreur à la fois, dans cet ordre : `self_reference`, `not_found`, `not_in_allowed_procedures`, `brouillon_not_allowed`. Avec une cible, une valeur qui n'est pas uniquement composée de chiffres donne `not_found` ; sans cible, garder `Dossier.exists?`. Textes :
  - `not_in_allowed_procedures: "Ce dossier ne correspond pas à la démarche attendue : %{procedures}."`, avec `procedures` = libellés entre « », séparés par une virgule
  - `brouillon_not_allowed: "Ce dossier n’a pas encore été déposé."`
- [ ] **Step 4: Vérifier le succès** : même commande, PASS.
- [ ] **Step 5: Commit** : `git commit -m "feat(dossier_link): contrôler la démarche du dossier cité"`

### Task 5: Liste des dossiers et « Autre numéro »

**Files:**
- Modify: `app/models/champs/dossier_link_champ.rb`
- Modify: `app/components/editable_champ/dossier_link_component.rb`, `dossier_link_component/dossier_link_component.{html.haml,fr.yml,en.yml}` (liste et saisie)
- Modify: `app/components/dsfr/input_status_message_component.rb` et ses traductions (résumé et information « autre compte »)
- Modify: `config/locales/models/champs/dossier_link_champ/{fr,en}.yml` (texte d'aide)
- Create: `spec/components/editable_champ/dossier_link_component_spec.rb`
- Test: `spec/models/champs/dossier_link_champ_spec.rb`, `spec/components/input_status_message_component_spec.rb`

**Interfaces:**
- Consumes: `linkable_procedures`, `linked_dossier`, `dossier_link_limited?`.
- Produces, modèle : `OTHER = '__other__'`, `other?`, `value=`, `value_other`, `value_other=`, `linkable_dossiers_for(user) -> Hash{Procedure => Array<Dossier>}`.
- Produces, composant : `selectable?`, `other_selected?`.

- [ ] **Step 1: Écrire les specs en échec**

Modèle :

```ruby
it 'switches to another number, then back to the list' do
  champ.assign_attributes(value: '__other__', value_other: '123')
  expect(champ).to have_attributes(value: '123', other?: true)
  champ.value = dossier_cible.id.to_s
  expect(champ).to have_attributes(value: dossier_cible.id.to_s, other?: false)
end
it 'leaves value_json untouched for a plain number' do
  champ.value = '123'
  expect(champ.value_json).to be_nil
end
```

`linkable_dossiers_for(user)` : contient les dossiers déposés, du plus récent au plus ancien ; exclut le brouillon, la corbeille, le dossier en cours, une autre démarche et un autre compte.

Composant (connexion simulée par `allow_any_instance_of(EditableChamp::DossierLinkComponent).to receive(:current_user)`) :

| Situation | Attendu |
|---|---|
| Titulaire avec dossiers | `select` avec « N° X - déposé le JJ/MM/AAAA - en instruction » et « Autre numéro de dossier… », rien de présélectionné |
| Deux cibles | un `optgroup` par démarche qui a des dossiers |
| « Autre numéro » choisi | champ texte `value_other` visible |
| Valeur enregistrée absente de la liste (corbeille, autre compte) | « Autre numéro » sélectionné, numéro conservé |
| Deux lignes de répétition, états différents | chaque ligne garde le sien |
| Invité | champ texte, aucun numéro des dossiers du titulaire dans la page |
| Annotation privée | champ texte |
| Titulaire sans dossier dans la cible | champ texte et message d'absence ; lien vers la démarche seulement si elle est publiée |
| Dossier valide d'un autre compte | résumé et information « autre compte » |
| Dossier d'une autre démarche | ni résumé ni information, même avant validation (contrôle sur le champ, comme `self_reference?`) |
| Aucune cible | rendu actuel, sans information « autre compte » |

- [ ] **Step 2: Vérifier l'échec** : lancer les deux fichiers, FAIL.
- [ ] **Step 3: Implémenter.**
  - `selectable?` : champ public, `dossier_link_limited?`, personne connectée titulaire du dossier, au moins un dossier à proposer.
  - `other_selected?` : `@champ.other?`, ou valeur présente mais absente de la liste.
  - Requête : dossiers de `user`, `visible_by_user`, état dans `Dossier::SOUMIS`, une seule requête pour toutes les cibles.
  - Reprendre le balisage d'accessibilité de `drop_down_list_component` et `drop_down_other_input_component`.
  - `value=` ne touche à `value_json` que pour `OTHER` ou si `other?` était vrai.
  - Textes fr :
    - `option: "N° %{id} - déposé le %{date} - %{state}"` (état : `activerecord.attributes.dossier/state`, en minuscules)
    - `other_option: "Autre numéro de dossier…"`, `other_label: "Numéro du dossier"`, `select_placeholder: "Sélectionnez un dossier"`
    - `no_dossier: "Vous n’avez pas de dossier déposé dans la démarche %{procedures}. Saisissez le numéro communiqué par la personne qui l’a déposé."`
    - `start_procedure: "Déposer un dossier dans la démarche « %{libelle} »"`
    - `other_account: "Ce dossier a été déposé depuis un autre compte que le vôtre."`
    - texte d'aide du champ, valable dans les deux modes : `"Le numéro d’un dossier déposé sur %{application_name}"`
- [ ] **Step 4: Vérifier le succès** : mêmes fichiers, PASS ; chercher l'ancien texte d'aide dans `spec/` et adapter les specs concernées.
- [ ] **Step 5: Commit** : `git commit -m "feat(dossier_link): proposer les dossiers de l'usager et « Autre numéro »"`

### Task 6: Parcours complet

**Files:**
- Create: `spec/system/users/dossier_link_spec.rb`, `spec/system/administrateurs/dossier_link_procedures_spec.rb`

- [ ] **Step 1: Écrire les scénarios** (mise en place comme `formula_multiple_choice_spec.rb`)
  - Usager : choisir un dossier dans la liste, attendre la sauvegarde, recharger ; la valeur et la sélection sont conservées.
  - Usager : choisir « Autre numéro de dossier… », le champ texte apparaît ; saisir un dossier d'un autre compte dans la cible ; l'information s'affiche et le dépôt réussit.
  - Usager : saisir le numéro du dossier en cours ; le dépôt est refusé avec le message de la tâche 1.
  - Administrateur : activer « Limiter à certaines démarches », choisir une démarche dont le libellé contient une espace, recharger ; elle est toujours sélectionnée.
- [ ] **Step 2: Lancer** : `NO_HEADLESS= bundle exec rspec spec/system/users/dossier_link_spec.rb spec/system/administrateurs/dossier_link_procedures_spec.rb spec/system/users/brouillon_spec.rb`, PASS. Corriger le code, pas le scénario, si un parcours échoue.
- [ ] **Step 3: Commit** : `git commit -m "test(dossier_link): parcours usager et administrateur"`
- [ ] **Step 4: Faire valider l'écran par l'utilisateur** avant d'ouvrir la PR.

---

## PR 3

### Task 7: Copier le lien prérempli

**Files:**
- Create: `app/components/types_de_champ_editor/dossier_link_prefill_component.rb` et `dossier_link_prefill_component/dossier_link_prefill_component.{html.haml,fr.yml}`
- Modify: `app/components/types_de_champ_editor/champ_component/champ_component.html.haml` (bloc `dossier_link?`, après `visa?`)
- Test: `spec/components/types_de_champ_editor/dossier_link_prefill_component_spec.rb`, `spec/models/concerns/mail_template_concern_spec.rb`

**Interfaces:**
- Consumes: `Dsfr::CopyButtonComponent.new(text:, title:)`, `TypeDeChamp#to_typed_id_for_query`.
- Produces: `TypesDeChampEditor::DossierLinkPrefillComponent.new(procedure:, type_de_champ:)`, avec `prefill_link -> String`.

- [ ] **Step 1: Écrire les specs en échec**

```ruby
it 'builds the link with the mail tag' do
  expect(component.prefill_link).to end_with("/commencer/#{procedure.path}?champ_#{tdc.to_typed_id_for_query}=--numéro du dossier--")
end
```

Rendu : présent pour un champ public d'une démarche publiée ; absent si la démarche est en test, si le champ n'existe que dans le brouillon de révision, si c'est une annotation ou s'il est dans une répétition.

E-mail : un `closed_mail` dont le corps contient `prefill_link` donne, par `body_for_dossier(dossier)`, la même adresse finissant par `=#{dossier.id}`.

- [ ] **Step 2: Vérifier l'échec** : lancer les deux fichiers, FAIL.
- [ ] **Step 3: Implémenter.** Construire l'adresse comme `PrefillDescription#prefill_link` (même hôte, sans encoder la balise). Textes : bouton « Copier le lien prérempli » ; aide « À coller dans l’e-mail d’acceptation de la démarche dont vous attendez le numéro : l’usager arrivera ici avec le bon numéro déjà rempli. »
- [ ] **Step 4: Vérifier le succès** : mêmes fichiers, PASS.
- [ ] **Step 5: Vérifier à la main dans l'application** : coller le lien dans l'éditeur d'e-mail, enregistrer, accepter un dossier, ouvrir le lien reçu ; le champ est rempli. Si l'éditeur altère la balise, s'arrêter et le signaler avant d'ouvrir la PR.
- [ ] **Step 6: Commit** : `git commit -m "feat(dossier_link): copier un lien prérempli pour les e-mails"`
