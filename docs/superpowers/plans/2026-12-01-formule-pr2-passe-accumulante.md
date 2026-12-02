# Champ formule, PR 2 : passe accumulante — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Un seul chemin de calcul des formules d'un dossier — la passe — qui garde en mémoire chaque résultat par `(champ, ligne)`, enregistre les formules-ligne comme les autres, fige les dossiers terminés, et sert l'affichage des valeurs non figées par `Champs::FormuleChamp#value`.

**Architecture:** `FormulaPass` (un par dossier) parcourt les formules dans l'ordre de `revision.formula_graph`, range chaque résultat dans un accumulateur keyé `[stable_id, row_id]`, et répond aux lectures de l'évaluateur. `FormulaCalculationService` est réduit à l'évaluation d'une expression ; les fonctions du langage et les messages d'erreur partent dans `FormulaLanguage`, le typage et la mise en forme dans `FormulaValues`. `DossierFormulaRefreshConcern` garde ses méthodes publiques, qui deviennent des appels à la passe. Le bloc PF de `project_champ` disparaît.

**Tech Stack:** Ruby 3.3, Rails 7, RSpec, Capybara + Playwright (headless), Dentaku, maintenance_tasks.

**Spec:** `docs/superpowers/specs/2026-11-27-formule-refonte-graphe-et-passe-design.md` (§ 3, § 4, § 6.2 à 6.5, § 7 « PR 2 », § 8 « Nouveaux, PR 2 »). À lire avant de commencer.

## Global Constraints

- Branche `feature/formule-passe-accumulante`, depuis `devpf` (qui contient la PR 1, #644). PR vers `devpf`, merge simple, `gh pr create --repo govpf/mes-demarches`.
- Aucun changement fonctionnel du langage : fonctions, syntaxe, messages d'erreur et valeurs calculées restent identiques. `spec/services/formula_calculation_service_spec.rb` est le filet : il reste vert sans modification de ses attentes de valeur.
- Aucune migration de schéma. Le format de `formule_deps` ne change pas. Le stockage des erreurs dans la valeur (`"Erreur : …"`) ne change pas.
- Les méthodes publiques `refresh_formulas_after`, `compute_initial_formulas`, `compute_formulas_in_order`, `refresh_state_dependent_formulas`, `refresh_clock_dependent_formulas(scope:)`, `refresh_formulas_with_identite_dependents`, `formula_champs_downstream_of` gardent leur nom ; leurs sites d'appel dans l'application ne bougent pas. La convention de déclenchement explicite (`CLAUDE.md`, « Cascade des formules ») reste telle quelle : aucun callback ActiveRecord ajouté.
- Fichiers upstream (`dossier_champs_concern.rb`, `champ.rb`, `procedure_revision.rb`…) : on y retire du code PF ; ce qui reste est une accroche d'une ligne taguée `# pf:`. Aucune ligne formule ne reste dans `project_champ`.
- Deux portes vers le privé upstream, chacune à un seul endroit de `FormulaPass` : la lecture par `dossier.send(:champs_on_stream)`, l'écriture par `dossier.send(:champ_upsert_by!, …)`. Ne recopier aucune logique upstream (flux, lignes vivantes : appeler `dossier.repetition_row_ids`).
- Dossiers déposés non terminés : ce qui se recalcule aujourd'hui continue de se recalculer, ni plus ni moins (rebase, retour API Entreprise, transitions d'état, identité, job de nuit limité aux annotations privées).
- Le format hérité `{123}` est supprimé sans conversion (zéro expression en production).
- Tests : en local, seulement les specs citées par chaque tâche ; jamais `bundle exec rspec` sans chemin. Specs système en headless (`NO_HEADLESS=`). La suite complète tourne dans la CI de la PR.
- Piège de mise en place des specs : la factory `dossier` partage l'instance `procedure.active_revision`. Poser les expressions avant de créer ou lire le dossier, ou le recharger (`Dossier.find(dossier.id)`).
- Commentaires de code en français, tagués `# pf:`. Un commit par tâche, message en français, terminé par `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`. Ajouter les fichiers à l'index par leur chemin.

## Décisions prises en écrivant le plan (à valider par clautier)

1. **Typage : regroupé, pas fusionné.** Les trois conversions actuelles (valeur scalaire, valeur d'une ligne pour un agrégat, sortie d'une formule) déménagent dans `FormulaValues` sans changer de comportement. Elles diffèrent sur des points visibles dans le langage (champ vide → 0 en scalaire mais ignoré dans un agrégat ; entier ou flottant) : les fusionner changerait des résultats.
2. **L'accumulateur garde la valeur au format enregistré** (la chaîne stockée) pour une formule, et la type à la lecture par `FormulaValues` : c'est exactement le chemin actuel d'une formule lue par une autre.
3. **Toute création d'un champ formule par la passe est une écriture système** (`system_write: true`), sauf deux refus : jamais d'annotation privée sur un tampon, jamais rien sur le flux en lecture seule `user:history`.
4. **`updated_at`** : les recalculs d'horloge et d'état ne le modifient pas (comme aujourd'hui) ; les autres le mettent à jour (comme aujourd'hui).
5. **Dossier terminé** : en plus des deux exceptions du § 6.4 (transition d'état, source = annotation privée), le rebase et la tâche de rattrapage calculent. Le rebase d'un dossier terminé n'arrive que par action manuelle (`can_rebase?` l'exclut).
6. **Champ formule non enregistré sur un dossier terminé** (oublié par le rattrapage) : `value` renvoie la valeur en base, donc vide, affichée « — ». Pas de calcul.
7. **`compute_formulas_in_order`** perd ses options mortes (`seed_overrides`, `persist`, `create_missing`, `row_id`) et ne renvoie plus de hash ; il garde `only:` et `system_write:`.
8. **Ligne ajoutée ou supprimée** : le périmètre inclut les formules-ligne du bloc (toutes ses lignes vivantes) en plus de l'aval du bloc, sinon les formules d'une nouvelle ligne ne seraient jamais créées.

## Review Focus

1. **Condition de visibilité qui lit une formule pendant que la passe calcule** (`champ.visible?` → condition → `FormuleChamp#value` → passe) : pas de récursion infinie ; la lecture réentrante reçoit la valeur de l'accumulateur ou, à défaut, la valeur en base. Test en tâche 6.
2. **Formule en erreur** (`"Erreur : …"`, division par zéro, source vide) au milieu d'une chaîne : l'aval est calculé avec cette valeur comme aujourd'hui, la passe continue. Test en tâche 3.
3. **Bloc sans aucune ligne, ligne supprimée** : agrégats recalculés (`NB` = 0), aucun champ créé pour une ligne morte. Test en tâche 4.
4. **Source modifiée sur le tampon usager d'un dossier en construction** : les formules publiques en aval sont écrites sur le tampon, aucune annotation privée n'est écrite, et la fusion du tampon recalcule les annotations (formules-ligne de blocs privés comprises). Test en tâche 4.
5. **Deux lectures de la même formule dans la même requête après modification d'une source** (enregistrement puis réaffichage Turbo sur un dossier de test) : la seconde lecture voit la nouvelle valeur. Test en tâche 6.

---

## Structure des fichiers

| Fichier | Rôle |
|---|---|
| `app/services/formula_language.rb` (créé) | Fonctions du langage, calculateur Dentaku, traduction des erreurs. |
| `app/services/formula_values.rb` (créé) | Typage d'une valeur lue, mise en forme d'un résultat. |
| `app/services/formula_pass.rb` (créé) | La passe : périmètre, accumulateur, lectures, enregistrement, règle des dossiers terminés. |
| `app/services/formula_calculation_service.rb` | Réduit à l'évaluation d'une expression (≤ 150 lignes). |
| `app/services/formula_dependency_graph.rb` | + `row_formula_stable_ids`, `private_formula_stable_ids`. |
| `app/models/concerns/dossier_formula_refresh_concern.rb` | Points d'entrée → passe ; `formula_pass`, `reset_formula_pass`. |
| `app/models/champs/formule_champ.rb` | `value` ; − `compute_value_from_formula`. |
| `app/models/types_de_champ/formule_type_de_champ.rb` | Lectures par `champ.value` ; appels à `FormulaLanguage`. |
| `app/models/concerns/dossier_champs_concern.rb` | − bloc PF de `project_champ` ; bloc PF de la fusion réduit à une ligne. |
| `app/tasks/maintenance/t20261201create_missing_formula_champs_task.rb` (créé) | Rattrapage des champs formule manquants. |

---

### Task 1: `FormulaLanguage`, le langage hors du service

**Files:**
- Create: `app/services/formula_language.rb`, `spec/services/formula_language_spec.rb`
- Modify: `app/services/formula_calculation_service.rb`, `app/models/types_de_champ/formule_type_de_champ.rb` (3 appels), `spec/services/formula_calculation_service_spec.rb`, `spec/models/types_de_champ/formule_type_de_champ_spec.rb`

**Interfaces:**
- Produces (module à méthodes de module) :
  - `FormulaLanguage.calculator → Dentaku::Calculator` (fonctions FR enregistrées ; remplace `FormulaCalculationService.new_calculator`)
  - `FormulaLanguage.translate_error(exception) → String`
  - `FormulaLanguage.detect_equals_operator_hint(expression) → String | nil`
  - `FormulaLanguage.coerce_to_list(value) → Array`
  - constantes `OPERATOR_SYMBOLS`, `NATIVE_TO_FR_NAMES` déménagées.

- [ ] **Step 1: Déplacer les specs** — les `describe` de `formula_calculation_service_spec.rb` qui portent sur `.new_calculator`, `.translate_error`, `.detect_equals_operator_hint` vont dans `formula_language_spec.rb`, attentes inchangées, appels renommés (`described_class.calculator`…).
- [ ] **Step 2: Lancer, constater l'échec** — `bundle exec rspec spec/services/formula_language_spec.rb` → `uninitialized constant FormulaLanguage`.
- [ ] **Step 3: Déménager le code** — `create_calculator`, `add_french_functions`, `add_french_date_functions`, `to_date`, `coerce_to_list`, `parse_json_array`, `translate_error`, `sanitize_meta`, `format_operator`, `detect_equals_operator_hint` et les deux constantes, corps inchangés. Le service appelle `FormulaLanguage.calculator` et `FormulaLanguage.translate_error`. `FormuleTypeDeChamp` appelle `FormulaLanguage` aux trois endroits. Aucune méthode de classe ne reste sur le service.
- [ ] **Step 4: Supprimer le code mort du service** — `resolve_field_references`, `find_champ_by_label`, `find_champ_by_stable_id`, `get_champ_numeric_value`, `extract_number_from_text`, la branche `if /^\d+$/.match?(reference)` de `resolve_column_references`, la classe `CalculationError` si elle n'a aucun usage. Supprimer les exemples de spec qui ne testaient que le format `{123}` et les lister dans le rapport.
- [ ] **Step 5: Vérifier** — `bundle exec rspec spec/services/formula_language_spec.rb spec/services/formula_calculation_service_spec.rb spec/models/types_de_champ/formule_type_de_champ_spec.rb spec/models/champs/formule_champ_spec.rb` → PASS ; `grep -rn "new_calculator\|FormulaCalculationService.translate_error\|FormulaCalculationService.detect_equals" app spec` → rien.
- [ ] **Step 6: Commit** — `refactor(formule): fonctions du langage et messages d'erreur dans FormulaLanguage`

---

### Task 2: `FormulaValues`, typage et mise en forme

**Files:**
- Create: `app/services/formula_values.rb`, `spec/services/formula_values_spec.rb`
- Modify: `app/services/formula_calculation_service.rb`

**Interfaces:**
- Produces (module à méthodes de module, corps repris tels quels du service) :
  - `FormulaValues.typed(value, column_type) → Object` — ex `format_value_for_dentaku` ; `column_type` ∈ `:integer`, `:decimal`, `:boolean`, `:date`, `:datetime`, `:enums`, autre.
  - `FormulaValues.typed_row_value(champ, tdc) → Object | nil` — ex `coerce_repetition_champ_value` ; lit `champ.value`.
  - `FormulaValues.typed_formula_output(string, output_type) → Object` — ex `coerce_formule_output`.
  - `FormulaValues.format_result(result) → String` — ex `format_result`.

- [ ] **Step 1: Écrire la spec de caractérisation**, une table par fonction, valeurs relevées sur le code actuel avant tout déplacement :

```ruby
describe FormulaValues do
  it '.typed convertit selon le type de colonne' do
    expect(described_class.typed('', :integer)).to eq(0)
    expect(described_class.typed('12', :integer)).to eq(12)
    expect(described_class.typed('3', :decimal)).to eq(3)
    expect(described_class.typed('3.7', :decimal)).to eq(3.7)
    expect(described_class.typed(4.0, :decimal)).to eq(4)
    expect(described_class.typed('true', :boolean)).to be(true)
    expect(described_class.typed('false', :boolean)).to be(false)
    expect(described_class.typed('', :date)).to be_nil
    expect(described_class.typed('2026-01-15', :date)).to eq(Date.new(2026, 1, 15))
    expect(described_class.typed('pas une date', :date)).to be_nil
    expect(described_class.typed('["Vélo","Bus"]', :enums)).to eq(['Vélo', 'Bus'])
    expect(described_class.typed(nil, :enums)).to eq([])
    expect(described_class.typed(nil, :text)).to eq('')
  end

  it '.typed_formula_output convertit la sortie enregistrée' do
    expect(described_class.typed_formula_output('1000', 'number')).to eq(1000)
    expect(described_class.typed_formula_output('3.5', 'number')).to eq(3.5)
    expect(described_class.typed_formula_output('true', 'boolean')).to be(true)
    expect(described_class.typed_formula_output('2026-01-15', 'date')).to eq(Date.new(2026, 1, 15))
    expect(described_class.typed_formula_output('abc', nil)).to eq('abc')
  end

  it '.format_result met en forme pour le stockage' do
    expect(described_class.format_result(3)).to eq('3')
    expect(described_class.format_result(3.0)).to eq('3')
    expect(described_class.format_result(3.50)).to eq('3.5')
    expect(described_class.format_result(Rational(7, 1))).to eq('7')
    expect(described_class.format_result(true)).to eq('true')
    expect(described_class.format_result(Date.new(2026, 1, 15))).to eq('2026-01-15')
    expect(described_class.format_result([])).to eq('')
    expect(described_class.format_result(['Vélo', 'Bus'])).to eq('["Vélo", "Bus"]')
  end
end
```

Plus un exemple `.typed_row_value` par `type_champ` (`integer_number` `'5'` → 5, `decimal_number` `'5'` → 5.0, `yes_no` `'true'` → true, `checkbox` `'on'` → true, `date`, texte, valeur vide → nil, `formule` de sortie `number` `'1000'` → 1000), avec des champs construits en mémoire. Si une attente diffère du comportement actuel, c'est l'attente qu'on corrige.

- [ ] **Step 2: Lancer, constater l'échec** — `uninitialized constant FormulaValues`.
- [ ] **Step 3: Déménager** les quatre méthodes, corps inchangés ; le service les appelle par `FormulaValues.`. Dans le commentaire de `:enums`, retirer la mention de `seed_overrides` (il disparaît en tâche 4) mais garder `coerce_to_list`.
- [ ] **Step 4: Vérifier** — `bundle exec rspec spec/services/formula_values_spec.rb spec/services/formula_calculation_service_spec.rb` → PASS.
- [ ] **Step 5: Commit** — `refactor(formule): typage et mise en forme dans FormulaValues`

---

### Task 3: `FormulaPass`, accumulateur et lectures (calcul en mémoire)

**Files:**
- Create: `app/services/formula_pass.rb`, `spec/services/formula_pass_spec.rb`
- Modify: `app/services/formula_calculation_service.rb`

**Interfaces:**
- Consumes: `revision.formula_graph` (`node`, `formula_stable_ids`, `formula_types_de_champ`, `edges`), `FormulaLanguage.calculator`, `FormulaValues`, `FormulaColumnResolver`, `FormulaReferences.gsub`.
- Produces:
  - `FormulaPass.new(dossier)` — capture à la construction la révision, le graphe (une seule construction), **un** `FormulaColumnResolver` et les champs lus par `dossier.send(:champs_on_stream)` (seule ligne du projet PF qui appelle cette méthode privée), indexés par `public_id`.
  - `#compute(formule_champ) → String | nil` : valeur au format enregistré de cette formule pour `formule_champ.row_id`, mémorisée dans l'accumulateur.
  - `#value_for(champ) → String | nil` : idem, en lançant au premier appel le calcul de toutes les formules du dossier (ordre du graphe, toutes les lignes vivantes), sans rien enregistrer.
  - `#stale? → Boolean` : vrai si `dossier.send(:champs_on_stream)` n'est plus l'objet capturé (`equal?`) ou si le flux du dossier a changé.
  - Lecteur appelé par l'évaluateur : `#read_reference(column, path, row_id:) → Object`, `#read_rows(bloc_tdc) → Array<String>`, `#read_sub_values(bloc_tdc, sub_tdc) → Array`.
  - `FormulaCalculationService.new(dossier)` ; `#evaluate(expression, row_id:, reader:) → String | nil` (corps actuel de `compute_value` : résolution des références par le lecteur, Dentaku, `FormulaValues.format_result`, mêmes `rescue` et mêmes messages) ; `#compute_value(formule_champ)` gardé comme façade : `FormulaPass.new(@dossier).compute(formule_champ)`. L'option `value_overrides:` disparaît.

**Règles de lecture** (remplacent `extract_column_value`, `all_champs`, `line_formula_champ`, `unmaterialized_root_formula_champ`, `compute_line_formula_value`, `extract_repetition_values`, `repetition_live_row_ids`) :

- Clé de l'accumulateur : `[stable_id, row_id]`. La cible d'une référence est une formule-ligne (nœud de niveau `:row`) → clé `[stable_id, ligne courante]` ; sinon `[stable_id, nil]`.
- Référence à une **formule** (chemin `:value`) : valeur de l'accumulateur si présente ; sinon valeur en base du champ (`read_attribute(:value)`) si elle n'est pas vide ; sinon calcul immédiat de cette formule pour cette ligne, mémorisé (garantie « amont toujours disponible », couvre #618 et #642). La chaîne obtenue est typée comme aujourd'hui : posée sur un champ en mémoire, lue par `column.value(champ)`, puis `FormulaValues.typed(valeur, column.type)`.
- Référence à un **champ non formule** : champ `[stable_id, ligne courante]`, à défaut `[stable_id, nil]` ; absent → `nil` ; sinon `column.value(champ)` (ou `typed_value` / colonne liée pour un sous-chemin, comme aujourd'hui) puis `FormulaValues.typed`.
- Colonne système : `column.value(dossier)` puis `FormulaValues.typed`.
- `read_rows` : `dossier.repetition_row_ids(bloc_tdc)` (méthode upstream).
- `read_sub_values` : pour chaque ligne vivante, dans l'ordre : sous-champ formule → valeur de la formule pour cette ligne (même règle que ci-dessus), ignorée si vide, sinon `FormulaValues.typed_formula_output` ; autre sous-champ → `FormulaValues.typed_row_value`, `nil` ignoré.
- Réentrance : la passe tient l'ensemble des clés en cours de calcul. Une demande sur une clé en cours renvoie la valeur en base du champ, sans recalcul.

- [ ] **Step 1: Écrire la spec** — démarche publiée : public `[Nombre 'Coef', Formule 'Taux', Bloc 'Lignes' : [Nombre 'Prix', Formule 'Montant', Formule 'Net'], Formule 'Total', Formule 'Constante']`, privé `[Formule 'Annot']` ; `Taux = {Coef} * 2`, `Montant = {Prix} * {Taux}`, `Net = {Montant} + 1`, `Total = SOMME({Lignes/sub_Net})`, `Constante = 100`, `Annot = {Total} + {Constante}`. Dossier en brouillon, `Coef = 3`, deux lignes (`Prix` = 10 et 20), **aucun champ formule enregistré** (les supprimer en base si la factory les crée, puis recharger).

```ruby
it 'calcule toute la chaîne sans aucun champ formule enregistré' do
  pass = described_class.new(dossier)
  expect(pass.value_for(formule(taux))).to eq('6')
  expect(pass.value_for(formule(net, row_1))).to eq('61')
  expect(pass.value_for(formule(net, row_2))).to eq('121')
  expect(pass.value_for(formule(total))).to eq('182')
  expect(pass.value_for(formule(annot))).to eq('282')
end

it "n'enregistre rien" do
  expect { described_class.new(dossier).value_for(formule(total)) }.not_to change(Champ, :count)
end

it 'ne construit le graphe et le résolveur qu’une fois' do
  expect(FormulaColumnResolver).to receive(:new).once.and_call_original
  pass = described_class.new(dossier)
  pass.value_for(formule(total)); pass.value_for(formule(annot))
end

it 'ne recalcule pas une formule déjà dans l’accumulateur' do
  pass = described_class.new(dossier)
  pass.value_for(formule(total))
  expect_any_instance_of(FormulaCalculationService).not_to receive(:evaluate)
  pass.value_for(formule(annot))
end

it 'lit la valeur en base d’une formule hors accumulateur quand elle existe' do
  enregistrer(taux, nil, '999')
  expect(described_class.new(dossier).compute(formule(montant, row_1))).to eq('9990')
end

it 'continue quand une formule de la chaîne est en erreur' do   # focus 2
  set_expression(taux, '{Coef} / 0')
  pass = described_class.new(recharger)
  expect(pass.value_for(formule(taux))).to start_with('Erreur')
  expect(pass.value_for(formule(constante))).to eq('100')
end

it 'devient périmée quand le dossier change de flux ou vide son cache de champs' do
  pass = described_class.new(dossier)
  expect(pass.stale?).to be(false)
  dossier.send(:reset_champs_cache)
  expect(pass.stale?).to be(true)
end
```

`formule(tdc, row_id = nil)` construit le champ en mémoire (`tdc.build_champ(dossier:, row_id:, stream: dossier.stream)`).

- [ ] **Step 2: Lancer, constater l'échec** — `uninitialized constant FormulaPass`.
- [ ] **Step 3: Implémenter `FormulaPass` et réduire le service** selon les règles ci-dessus. Supprimer du service : `extract_column_value`, `line_formula_champ`, `unmaterialized_root_formula_champ`, `compute_line_formula_value`, `extract_repetition_values`, `extract_repetition_row_ids`, `repetition_live_row_ids`, `find_champ_by_stable_id_and_row`, `all_champs`, l'option et l'attribut `value_overrides`. Dans `DossierFormulaRefreshConcern`, les deux `FormulaCalculationService.new(self, value_overrides: overrides)` deviennent provisoirement `FormulaPass.new(self)` avec `pass.compute(champ)` à la place de `service.compute_value(champ)` (le hash `overrides` et `seed_overrides` ne sont plus lus ; ils sont supprimés en tâche 4).
- [ ] **Step 4: Vérifier** — `bundle exec rspec spec/services/formula_pass_spec.rb spec/services/formula_calculation_service_spec.rb spec/models/champs/formule_cascade_audit_spec.rb spec/models/concerns/dossier_formula_refresh_concern_spec.rb spec/models/champs/formule_champ_spec.rb` → PASS, aucune attente de valeur modifiée ; `wc -l app/services/formula_calculation_service.rb` ≤ 150.
- [ ] **Step 5: Commit** — `feat(formule): passe de calcul avec accumulateur par champ et par ligne`

---

### Task 4: périmètres, enregistrement et points d'entrée

**Files:**
- Modify: `app/services/formula_pass.rb`, `app/services/formula_dependency_graph.rb`, `app/models/concerns/dossier_formula_refresh_concern.rb`, `app/models/concerns/dossier_champs_concern.rb` (fusion du tampon)
- Test: `spec/services/formula_pass_spec.rb`, `spec/services/formula_dependency_graph_spec.rb`, `spec/models/concerns/dossier_formula_refresh_concern_spec.rb`, `spec/models/champs/formule_cascade_audit_spec.rb`

**Interfaces:**
- Produces:
  - `FormulaDependencyGraph#row_formula_stable_ids(bloc_stable_id) → Array<Integer>` (ordre de calcul) ; `#private_formula_stable_ids → Array<Integer>` (annotations racine et formules-ligne de blocs privés).
  - `FormulaPass::Scope = Data.define(:reason, :stable_ids, :row_id, :source_private)` — `reason` ∈ `:initial`, `:all`, `:targeted`, `:source`, `:rebase`, `:clock`, `:state`, `:identite`, `:backfill` ; `stable_ids` : `nil` (toutes) ou liste ; `row_id` : `nil` (toutes les lignes) ou une ligne ; `source_private` : booléen.
  - `FormulaPass#run(scope) → self` : calcule les formules du périmètre dans l'ordre du graphe (une formule-ligne : une fois par ligne vivante, ou la seule ligne de `scope.row_id`) et enregistre chaque résultat.
  - Dans le concern : `compute_formulas_in_order(only: nil, system_write: false) → nil` ; les autres méthodes publiques gardent leur signature.

**Règles d'enregistrement** (une méthode privée de la passe, seule à appeler `champ_upsert_by!`) :

- Champ existant sur le flux courant (`dossier.champs`, même `public_id`, même `stream`) : `update_columns` seulement si `read_attribute(:value)` diffère.
- Champ absent : créé par `dossier.send(:champ_upsert_by!, tdc, row_id, system_write: true)` sous `Dossier.no_touching`, puis `update_columns`.
- Jamais d'écriture d'une formule privée quand `dossier.stream` n'est pas `Champ::MAIN_STREAM` : la formule est sautée (ni calculée, ni écrite). Jamais d'écriture sur `Champ::USER_HISTORY_STREAM` : `run` ne fait rien.
- `updated_at` mis à `Time.zone.now` avec la valeur, sauf pour `:clock` et `:state` (valeur seule).
- Pour `:clock` et `:state`, une erreur sur une formule est journalisée (`[FormulaRefresh] dossier=… champ=… error=…`) et la passe continue ; pour les autres raisons elle remonte.

**Périmètres** (construits dans le concern) :

| Méthode | `reason` | `stable_ids` | `row_id` |
|---|---|---|---|
| `compute_initial_formulas` | `:initial` | toutes | toutes |
| `compute_formulas_in_order` sans option | `:all` | toutes | toutes |
| `compute_formulas_in_order(only:)` | `:targeted` | `only` | toutes |
| `compute_formulas_in_order(system_write: true)` | `:rebase` | `only` ou toutes | toutes |
| `refresh_formulas_after(champ)`, champ ordinaire | `:source` | `graph.downstream_of([champ.stable_id])` | `champ.row_id` |
| `refresh_formulas_after(champ)`, champ bloc répétable | `:source` | `row_formula_stable_ids(bloc)` + aval du bloc + aval de ces formules-ligne | toutes |
| `refresh_state_dependent_formulas` | `:state` | `flagged_with_downstream('has_state')` | toutes |
| `refresh_clock_dependent_formulas(scope:)` | `:clock` | `flagged_with_downstream('has_clock', private_only:)` | toutes |
| `refresh_formulas_with_identite_dependents` | `:identite` | `flagged_with_downstream('has_identite')` | toutes |

`refresh_formulas_after` garde ses gardes (champ sans `stable_id`, révision sans formule, champ source lui-même formule) et `with_champ_stream(champ)` ; `source_private` vaut `champ.type_de_champ.private?`. Chaque point d'entrée construit une passe neuve (`FormulaPass.new(self).run(scope)`) puis appelle `reset_formula_pass` (défini en tâche 6 ; en attendant, méthode vide dans le concern).

Dans `dossier_champs_concern.rb`, le bloc PF en fin de fusion du tampon (commentaire et trois lignes) devient une ligne : `recompute_private_formulas # pf: annotations privées recalculées une fois les sources promues sur main`, méthode du concern PF qui appelle `compute_formulas_in_order(only: graph.private_formula_stable_ids)` quand la liste n'est pas vide.

- [ ] **Step 1: Écrire les tests** (démarche de la tâche 3, références au format enregistré) :

```ruby
it 'enregistre les formules-ligne après la saisie d’un sous-champ' do
  set_value(prix, row_1, 50)
  dossier.refresh_formulas_after(champ(prix, row_1))
  expect(en_base(montant, row_1)).to eq('300')
  expect(en_base(net, row_1)).to eq('301')
  expect(en_base(total)).to eq('422')          # 301 + 121
  expect(en_base(annot)).to eq('522')
end

it 'crée les formules de la nouvelle ligne à l’ajout' do
  row_3 = dossier.repetition_add_row(lignes, updated_by: 'test')
  expect(en_base(montant, row_3)).to eq('0')
  expect(en_base(net, row_3)).to eq('1')
  expect(en_base(total)).to eq('183')
end

it 'recalcule l’agrégat à la suppression d’une ligne sans créer de champ pour elle' do   # focus 3
  dossier.compute_formulas_in_order
  expect { dossier.repetition_remove_row(lignes, row_2, updated_by: 'test') }.not_to change { Champ.where(row_id: row_2).count }
  expect(en_base(total)).to eq('61')
end

it 'compte zéro ligne sur un bloc vidé' do   # focus 3 — ajouter `Formule 'Nb' = NB({Lignes})`
  [row_1, row_2].each { dossier.repetition_remove_row(lignes, _1, updated_by: 'test') }
  expect(en_base(nb)).to eq('0')
end

it 'crée toutes les formules, formules-ligne comprises, au calcul initial' do
  dossier.compute_initial_formulas
  expect(Champ.where(dossier:, stable_id: [montant, net].map(&:stable_id)).count).to eq(4)
end

it 'ne réécrit pas une valeur inchangée' do
  dossier.compute_formulas_in_order
  expect { dossier.compute_formulas_in_order }.not_to change { Champ.where(dossier:).maximum(:updated_at) }
end

it 'ne modifie pas updated_at pour un recalcul d’horloge' do
  set_expression(annot, 'ANNEE(AUJOURDHUI())')
  travel_to(Time.zone.local(2026, 6, 15)) { recharger.compute_formulas_in_order }
  avant = en_base_champ(annot).updated_at
  travel_to(Time.zone.local(2027, 1, 2)) { recharger.refresh_clock_dependent_formulas(scope: :all) }
  expect(en_base(annot)).to eq('2027')
  expect(en_base_champ(annot).updated_at).to eq(avant)
end
```

Test du Review Focus 4, dossier `:en_construction` avec champs formule enregistrés sur le flux principal, source écrite sur `Champ::USER_BUFFER_STREAM` (reprendre la mise en place du test « tampon usager » existant du fichier) :

```ruby
it 'écrit les formules publiques sur le tampon, aucune annotation, puis recalcule les annotations à la fusion' do
  dossier.refresh_formulas_after(coef_sur_tampon)                       # Coef : 3 → 4
  expect(valeur(taux, stream: Champ::USER_BUFFER_STREAM)).to eq('8')
  expect(Champ.where(dossier:, stable_id: annot.stable_id, stream: Champ::USER_BUFFER_STREAM)).to be_empty
  dossier.merge_user_buffer_stream!
  expect(en_base(annot)).to eq('342')     # Total = (10 × 8 + 1) + (20 × 8 + 1) = 242 ; Annot = 242 + 100
end
```

Dans `formula_dependency_graph_spec.rb` : `row_formula_stable_ids(bloc)` rend les formules-ligne du bloc dans l'ordre ; `private_formula_stable_ids` inclut une formule-ligne de bloc privé.

- [ ] **Step 2: Lancer, noter les échecs** — les exemples « enregistre les formules-ligne », « nouvelle ligne », « calcul initial » échouent (champ formule-ligne absent en base).
- [ ] **Step 3: Implémenter** `Scope`, `run`, l'enregistrement, les deux méthodes du graphe, réécrire le concern. Supprimer du concern : `formule_champs_for_tdc`, `refresh_flagged_formulas`, tout usage d'`overrides` / `seed_overrides`, les options `persist`, `create_missing`, `row_id` de `compute_formulas_in_order`. Mettre à jour les commentaires d'en-tête (le concern décrit la passe, plus les deux moteurs).
- [ ] **Step 4: Adapter les specs existantes** qui passaient une option supprimée ou lisaient le hash renvoyé par `compute_formulas_in_order` : les réécrire sur la valeur en base, et lister chaque exemple modifié dans le rapport. Une attente de **valeur** existante ne change pas, sauf si elle affirmait qu'un champ formule-ligne n'existe pas en base : c'est alors le changement voulu, à signaler.
- [ ] **Step 5: Vérifier** — `bundle exec rspec spec/services/formula_pass_spec.rb spec/services/formula_dependency_graph_spec.rb spec/models/concerns/dossier_formula_refresh_concern_spec.rb spec/models/champs/formule_cascade_audit_spec.rb spec/models/concerns/dossier_clone_concern_spec.rb spec/models/concerns/dossier_rebase_concern_spec.rb spec/models/concerns/dossier_champs_concern_spec.rb spec/services/formula_calculation_service_spec.rb spec/jobs/cron/refresh_clock_dependent_formulas_job_spec.rb spec/graphql/annotation_spec.rb spec/models/etablissement_spec.rb` → PASS ; `grep -rn "formule_champs_for_tdc\|refresh_flagged_formulas\|seed_overrides\|value_overrides" app spec` → rien.
- [ ] **Step 6: Commit** — `feat(formule): tous les recalculs passent par la passe, formules-ligne enregistrées`

---

### Task 5: dossiers terminés figés

**Files:**
- Modify: `app/services/formula_pass.rb`
- Test: `spec/services/formula_pass_spec.rb`, `spec/models/concerns/dossier_formula_refresh_concern_spec.rb`

**Interfaces:**
- Produces: à l'entrée de `FormulaPass#run`, si `dossier.termine?`, la passe ne fait rien sauf quand `scope.reason` ∈ `:state`, `:rebase`, `:backfill`, ou quand `scope.reason == :source` et `scope.source_private`.

- [ ] **Step 1: Écrire les tests** — démarche : public `[Nombre 'Source', Formule 'Double', SIRET 'Siret']`, privé `[Nombre 'Note', Formule 'Bonus', Formule 'Délai']` ; `Double = {Source} * 2`, `Bonus = {Note} + {Double}`, `Délai = ANNEE({dossier_processed_at})` ; dossier accepté dont les formules sont enregistrées (`Source` = 5, `Note` = 1).

```ruby
it 'recalcule les formules qui dépendent d’une annotation privée modifiée' do
  set_value(note, nil, 10)
  dossier.refresh_formulas_after(champ(note))
  expect(en_base(bonus)).to eq('20')
end

it 'ignore la modification d’un champ public' do
  set_value(source, nil, 50)          # écriture directe en base
  dossier.refresh_formulas_after(champ(source))
  expect(en_base(double)).to eq('10')
end

it 'ignore un recalcul global (retour API Entreprise)' do
  Champ.where(dossier:, stable_id: source.stable_id).update_all(value: '50')
  recharger.compute_formulas_in_order
  expect(en_base(double)).to eq('10')
end

it 'ignore l’horloge et l’identité' do
  expect { recharger.refresh_clock_dependent_formulas(scope: :all); recharger.refresh_formulas_with_identite_dependents }
    .not_to change { Champ.where(dossier:).pluck(:value).sort }
end

it 'calcule encore à la transition d’état' do
  autre = create(:dossier, :en_instruction, procedure:)   # formules enregistrées
  travel_to(Time.zone.local(2030, 3, 1)) { autre.accepter!(instructeur: create(:instructeur), motivation: 'ok') }
  expect(en_base(delai, dossier: autre)).to eq('2030')
end

it 'calcule lors d’un rebase forcé' do
  Champ.where(dossier:, stable_id: source.stable_id).update_all(value: '50')
  recharger.compute_formulas_in_order(system_write: true)
  expect(en_base(double)).to eq('100')
end
```

(Si `accepter!` n'a pas cette signature, reprendre l'appel d'une spec existante de `dossier_state_concern_spec`.)

- [ ] **Step 2: Lancer, noter les échecs** — « ignore la modification d'un champ public », « ignore un recalcul global » et « ignore l'horloge et l'identité » échouent (la valeur change).
- [ ] **Step 3: Implémenter** la garde, à un seul endroit, avec un commentaire qui renvoie au § 6.4 du design doc.
- [ ] **Step 4: Vérifier** — les deux specs, plus `spec/models/concerns/dossier_state_concern_spec.rb spec/models/concerns/dossier_rebase_concern_spec.rb spec/jobs/refresh_clock_dependent_formulas_dossier_job_spec.rb` (si présent) → PASS.
- [ ] **Step 5: Commit** — `feat(formule): les formules d'un dossier terminé sont figées`

---

### Task 6: lecture de la valeur par `Champs::FormuleChamp#value`

**Files:**
- Modify: `app/models/champs/formule_champ.rb`, `app/models/concerns/dossier_formula_refresh_concern.rb`, `app/models/concerns/dossier_champs_concern.rb:19-48`, `app/models/types_de_champ/formule_type_de_champ.rb:39-72`
- Test: `spec/models/champs/formule_champ_spec.rb`, `spec/models/champs/formule_cascade_audit_spec.rb`, `spec/models/concerns/dossier_champs_concern_spec.rb`

**Interfaces:**
- Consumes: `FormulaPass#value_for`, `#stale?`.
- Produces:
  - `Dossier#formula_pass → FormulaPass` : passe d'affichage mémorisée sur le dossier, reconstruite si absente ou `stale?`.
  - `Dossier#reset_formula_pass → nil` : jette la passe mémorisée ; appelée à la fin de chaque point d'entrée d'écriture du concern.
  - `Champs::FormuleChamp#value → String | nil`.

**Règle de `value`** :

```ruby
  def value
    return super if formula_value_frozen?

    dossier.formula_pass.value_for(self)
  end
```

`formula_value_frozen?` (privée) est vrai quand : le champ porte une valeur posée par la passe (`value_computed?`, ajouté en tâche 3 : sans cette garde, le champ porteur que la passe remet à `column.value` rappellerait la passe) ; ou le champ n'a pas de dossier ou pas de révision ; ou le dossier est terminé ; ou le flux du champ est `Champ::USER_HISTORY_STREAM` ; ou le champ est enregistré et la révision du dossier n'est pas un brouillon. `blank?` reste défini sur `value`. La passe, elle, ne lit jamais `value` d'un champ formule : `read_attribute(:value)`.

- [ ] **Step 1: Écrire les tests**

Dans `formule_champ_spec.rb` (remplace le `describe` de `compute_value_from_formula`, mêmes cas, lus par `value`) :

```ruby
it 'renvoie la valeur en base pour un champ enregistré sur une révision publiée' do
  enregistrer(double, nil, '999')
  expect(projete(double).value).to eq('999')
end
it 'calcule un champ non enregistré' do
  expect(projete(double).value).to eq('10')          # Source = 5
end
it 'calcule toujours sur une révision brouillon' do   # dossier de test
  enregistrer(double_brouillon, nil, '999')
  expect(projete_test(double_brouillon).value).to eq('10')
end
it 'ne calcule pas sur un dossier terminé, même de test' do
  dossier_test.update_columns(state: 'accepte', processed_at: Time.zone.now)
  enregistrer(double_brouillon, nil, '999')
  expect(projete_test(double_brouillon).value).to eq('999')
end
it 'renvoie vide pour un champ non enregistré sur un dossier terminé' do
  expect(projete_termine(double).value).to be_nil
end
it 'rend telle quelle une valeur posée par la passe' do
  porteur = double.build_champ(dossier:, row_id: nil, stream: dossier.stream).tap { _1.value = '123' }.mark_value_as_computed!
  expect(dossier).not_to receive(:formula_pass)
  expect(porteur.value).to eq('123')
end
it 'ne calcule pas dans la vue « version d’origine »' do
  dossier.with_user_history_stream { expect(dossier.project_champ(double).value).to be_nil }
end
```

Dans `formule_cascade_audit_spec.rb` : retirer le `pending` du test « révision brouillon : formule racine chaînée après modification de l'expression amont » ; il doit passer tel quel.

Review Focus 5, même fichier, dossier de test :

```ruby
it 'voit la nouvelle valeur après la modification d’une source dans la même requête' do
  expect(dossier_test.project_champ(double).value).to eq('10')
  champ = dossier_test.champ_for_update(source, row_id: nil, updated_by: 'test')
  champ.update!(value: '7')
  dossier_test.refresh_formulas_after(champ)
  expect(dossier_test.project_champ(double).value).to eq('14')
end
```

Review Focus 1, même fichier : champ public `Texte 'Détail'` conditionné par `Double > 5`, placé après `Double`, et `Formule 'Écho' = {Détail}` ; dossier de test, `Source = 5`.

```ruby
it 'ne boucle pas quand une condition de visibilité lit une formule pendant la passe' do
  expect { Timeout.timeout(5) { dossier_test.project_champ(echo).value } }.not_to raise_error
  expect(dossier_test.project_champ(detail).visible?).to be(true)
end
```

- [ ] **Step 2: Lancer, noter les échecs** — au moins le test du brouillon réactivé et « calcule un champ non enregistré » lu hors `project_champ`.
- [ ] **Step 3: Implémenter**
  - `FormuleChamp#value` et sa garde ; supprimer `compute_value_from_formula` et réécrire le commentaire d'en-tête de la classe (un seul chemin : la passe).
  - `Dossier#formula_pass` et `#reset_formula_pass` dans le concern PF.
  - Supprimer de `project_champ` tout le bloc PF (commentaire et `if … end`, lignes 19 à 48) : la méthode se termine par `projected` juste après le `end` du `if/else`. Aucune ligne `# pf:` n'y reste.
  - `FormuleTypeDeChamp#champ_value` et `#champ_value_for_export` lisent `champ.value` au lieu de `champ.read_attribute(:value)`.
  - Passer en revue chaque `read_attribute(:value)` restant sur un champ formule (`grep -rn "read_attribute(:value)" app`) : dans la passe, la lecture brute est voulue ; ailleurs, lire `value`. Lister dans le rapport chaque occurrence et la décision prise.
- [ ] **Step 4: Vérifier** — `bundle exec rspec spec/models/champs/formule_champ_spec.rb spec/models/champs/formule_cascade_audit_spec.rb spec/models/concerns/dossier_champs_concern_spec.rb spec/models/types_de_champ/formule_type_de_champ_spec.rb spec/services/formula_pass_spec.rb spec/models/concerns/dossier_formula_refresh_concern_spec.rb spec/controllers/users/dossiers_controller_spec.rb spec/controllers/instructeurs/dossiers_controller_spec.rb "spec/controllers/api/v2/graphql_controller_n+1_spec.rb"` → PASS ; `grep -rn "dossier_champs_formule_recomputing\|compute_value_from_formula" app spec` → rien ; `git diff origin/devpf -- app/models/concerns/dossier_champs_concern.rb | grep '^+[^+]'` → une seule ligne ajoutée (l'accroche de la fusion du tampon).
- [ ] **Step 5: Commit** — `feat(formule): la valeur non figée d'une formule est lue dans la passe`

---

### Task 7: tâche de rattrapage des champs formule manquants

**Files:**
- Create: `app/tasks/maintenance/t20261201create_missing_formula_champs_task.rb`, `spec/tasks/maintenance/t20261201create_missing_formula_champs_task_spec.rb`
- Modify: `app/services/formula_pass.rb`

**Interfaces:**
- Produces:
  - `FormulaPass#backfill_missing_formulas(written_at:) → Integer` : pour chaque formule de la révision (racine ou ligne ; une formule-ligne : chaque ligne vivante de son bloc) **sans champ enregistré sur le flux principal**, crée le champ avec sa valeur calculée, `created_at` et `updated_at` égaux à `written_at` ; ne modifie aucun champ existant ; rend le nombre de champs créés. S'exécute sous `dossier.with_main_stream`, `Dossier.no_touching`, périmètre de raison `:backfill` (autorisé sur un dossier terminé).
  - `Maintenance::T20261201createMissingFormulaChampsTask` avec `include RunnableOnDeployConcern`, `include StatementsHelpersConcern` et `run_on_first_deploy` **actif**.

Décision prise à l'exécution (relecture de la tâche 6) : le rattrapage couvre **toutes** les formules sans champ, pas seulement les formules-ligne. Depuis la tâche 6, une formule non enregistrée d'un dossier terminé n'est plus calculée à l'affichage (« — ») ; sans rattrapage, une formule racine jamais enregistrée (dossier rebasé avant le correctif du rebase) perdrait sa valeur affichée.

**Règles de la tâche** :
- `collection` : les dossiers dont la révision contient au moins une formule, et dont la révision n'est pas la révision brouillon de sa démarche. Requête : révisions par `ProcedureRevisionTypeDeChamp.joins(:type_de_champ).where(types_de_champ: { type_champ: 'formule' }).distinct.pluck(:revision_id)`, moins `Procedure.pluck(:draft_revision_id)` ; puis `Dossier.where(revision_id: …)`.
- `process(dossier)` : `FormulaPass.new(dossier).backfill_missing_formulas(written_at: dossier.depose_at || dossier.created_at)`. Une erreur sur un dossier est journalisée (`[FormulaBackfill] dossier=… error=…`) et n'arrête pas la tâche.

- [ ] **Step 1: Écrire la spec** — démarche publiée avec bloc `[Nombre 'Prix', Formule 'Montant' = {Prix} * 2]` et `Formule 'Total' = SOMME({Lignes/sub_Montant})` ; trois dossiers, chacun avec deux lignes (`Prix` 10 et 20), champs `Montant` absents en base : un en construction (déposé le 2026-03-01), un accepté, un dossier d'une autre démarche sur révision brouillon.

```ruby
it 'crée les champs formule-ligne manquants, datés du dépôt' do
  described_class.process(en_construction)
  champs = Champ.where(dossier: en_construction, stable_id: montant.stable_id)
  expect(champs.pluck(:value).sort).to eq(['20', '40'])
  expect(champs.pluck(:updated_at).uniq).to eq([en_construction.depose_at])
end
it 'traite aussi un dossier terminé' do
  expect { described_class.process(accepte) }.to change { Champ.where(dossier: accepte, stable_id: montant.stable_id).count }.by(2)
end
it 'ne réécrit aucun champ existant' do
  enregistrer(total, nil, '999', dossier: en_construction)
  expect { described_class.process(en_construction) }.not_to change { en_base(total, dossier: en_construction) }
end
it 'ne touche pas le dossier' do
  expect { described_class.process(en_construction) }.not_to change { en_construction.reload.updated_at }
end
it 'crée aussi une formule racine jamais enregistrée' do
  Champ.where(dossier: accepte, stable_id: total.stable_id).delete_all
  described_class.process(accepte)
  expect(en_base(total, dossier: accepte)).to eq('60')
end
it 'est sans effet à la seconde exécution' do
  described_class.process(en_construction)
  expect { described_class.process(en_construction) }.not_to change(Champ, :count)
end
it 'exclut les dossiers sur révision brouillon' do
  expect(described_class.collection).to contain_exactly(en_construction, accepte)
end
```

- [ ] **Step 2: Lancer, constater l'échec** — constante de la tâche inconnue.
- [ ] **Step 3: Implémenter** `backfill_missing_formulas` et la tâche.
- [ ] **Step 4: Vérifier** — la spec de la tâche et `spec/services/formula_pass_spec.rb` → PASS.
- [ ] **Step 5: Commit** — `feat(formule): tâche de rattrapage des champs formule manquants`

---

### Task 8: scénarios système et documentation

**Files:**
- Create: `spec/system/users/formula_pass_spec.rb`, `spec/system/administrateurs/formula_test_dossier_spec.rb`, `spec/system/instructeurs/formula_frozen_dossier_spec.rb`
- Modify: `CLAUDE.md` (section « Cascade des formules »)

**Interfaces:**
- Consumes: tout ce qui précède, à travers l'interface. Modèles de forme : `spec/system/users/formula_graph_order_spec.rb`, `spec/system/users/formula_repetition_chained_line_spec.rb`, `spec/system/instructeurs/formula_root_constant_spec.rb`.

- [ ] **Step 1: Écrire trois scénarios**

Scénario 1 — usager, bloc avec formule-ligne chaînée et agrégat, puis rechargement : démarche `[Bloc 'Lignes' : [Nombre 'Prix', Formule 'Montant' = {Prix} * 2, Formule 'Net' = {Montant} + 1], Formule 'Total' = SOMME({Lignes/sub_Net})]`. L'usager saisit `Prix = 10` sur la première ligne, ajoute une ligne, saisit `Prix = 20` ; la page affiche `Net = 21` et `Net = 41` dans leurs lignes et `Total = 62`. Il recharge la page : mêmes valeurs. En base, les quatre champs formule-ligne existent.

Scénario 2 — administrateur, dossier de test, modification d'une expression amont : démarche brouillon `[Nombre 'Montant', Formule 'Double' = {Montant} * 2, Formule 'Plus un' = {Double} + 1]`. Sur son dossier de test, `Montant = 10` affiche `Plus un = 21`. L'administrateur change `Double` en `{Montant} * 3` dans l'éditeur, revient sur le dossier de test : `Double = 30` et `Plus un = 31`, sans nouvelle saisie.

Scénario 3 — instructeur, annotation modifiée sur un dossier accepté : démarche de la tâche 5. Sur le dossier accepté, l'instructeur passe `Note` de 1 à 10 : `Bonus` affiche 20. La formule publique `Double` reste à 10.

Chaque valeur est affirmée à l'écran, en texte exact, dans son champ.

- [ ] **Step 2: Lancer** — `NO_HEADLESS= bundle exec rspec spec/system/users/formula_pass_spec.rb spec/system/administrateurs/formula_test_dossier_spec.rb spec/system/instructeurs/formula_frozen_dossier_spec.rb` puis `NO_HEADLESS= bundle exec rspec spec/system/users/formula_graph_order_spec.rb spec/system/users/formula_cascade_spec.rb spec/system/users/formula_repetition_root_source_spec.rb spec/system/users/formula_repetition_chained_line_spec.rb spec/system/users/formula_repetition_aggregate_spec.rb spec/system/users/formula_multiple_choice_spec.rb spec/system/users/formula_type_aware_display_spec.rb spec/system/instructeurs/formula_root_constant_spec.rb spec/system/users/identifiant_entreprise_spec.rb` → PASS.
- [ ] **Step 3: Preuve de discrimination** — remettre temporairement dans `FormuleChamp#value` un simple `super`, relancer le scénario 2 : il doit échouer (`Plus un` reste à 21). Restaurer par `git checkout -- app/models/champs/formule_champ.rb`, vérifier `git status --short app`.
- [ ] **Step 4: Mettre à jour `CLAUDE.md`** — dans « Cascade des formules » : remplacer les mentions de `compute_formulas_in_order` comme moteur par la passe (`FormulaPass`), dire que les formules-ligne sont enregistrées, que les dossiers terminés sont figés (deux exceptions), et que l'affichage d'une valeur non figée passe par `Champs::FormuleChamp#value`. Dix lignes modifiées au plus ; la liste des sites qui déclenchent la cascade ne change pas.
- [ ] **Step 5: Vérifications finales** — `bundle exec rubocop` sur les fichiers touchés → aucune offense ; `wc -l app/services/formula_calculation_service.rb app/services/formula_pass.rb app/services/formula_language.rb app/services/formula_values.rb` rapporté ; `git diff origin/devpf --stat -- app/models/concerns/dossier_champs_concern.rb app/models/champ.rb app/models/procedure_revision.rb` rapporté.
- [ ] **Step 6: Commit** — `test(formule): scénarios système de la passe accumulante`. Ne rien pousser : le push et la PR attendent l'accord de clautier.
