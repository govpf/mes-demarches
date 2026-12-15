# frozen_string_literal: true

describe TypesDeChamp::FormuleTypeDeChamp do
  let(:type_de_champ) { build(:type_de_champ_formule, formule_expression: expression) }
  let(:formule_type_de_champ) { TypesDeChamp::FormuleTypeDeChamp.new(type_de_champ) }

  describe 'validation' do
    context 'with valid expression' do
      let(:expression) { '1 + 1' }

      it 'is valid' do
        expect(formule_type_de_champ).to be_valid
        expect(type_de_champ).to be_valid
      end
    end

    context 'with simple field reference' do
      let(:expression) { '{Montant HT} * 1.20' }

      it 'is valid' do
        expect(formule_type_de_champ).to be_valid
        expect(type_de_champ).to be_valid
      end
    end

    context 'with text formula' do
      let(:expression) { 'CONCAT({Prénom}, " ", {Nom})' }

      it 'is valid' do
        expect(formule_type_de_champ).to be_valid
        expect(type_de_champ).to be_valid
      end
    end

    context 'with too long expression' do
      let(:expression) { 'A' * 1001 }

      it 'is invalid' do
        expect(type_de_champ).not_to be_valid
        expect(type_de_champ.errors[:formule_expression]).to be_present
      end
    end

    context 'with invalid field reference' do
      let(:expression) { '{}' }

      it 'is invalid' do
        expect(type_de_champ).not_to be_valid
        expect(type_de_champ.errors[:formule_expression]).to be_present
      end
    end

    context 'with blank expression' do
      let(:expression) { '' }

      it 'is valid' do
        expect(formule_type_de_champ).to be_valid
        expect(type_de_champ).to be_valid
      end
    end
  end

  # pf: La détection de cycle est faite STATIQUEMENT à la save du TDC
  # (et plus au runtime). Une formule qui s'auto-référence (directement
  # ou via une chaîne d'autres formules) est refusée dès l'enregistrement
  # avec une erreur :circular_reference.
  describe 'circular reference detection' do
    let(:procedure) {
      create(:procedure, :published, types_de_champ_public: [
        { type: :formule, libelle: 'A' },
        { type: :formule, libelle: 'B' },
        { type: :formule, libelle: 'C' },
      ])
    }
    let(:revision) { procedure.active_revision }
    let(:tdc_a) { revision.types_de_champ_public.find { |t| t.libelle == 'A' } }
    let(:tdc_b) { revision.types_de_champ_public.find { |t| t.libelle == 'B' } }
    let(:tdc_c) { revision.types_de_champ_public.find { |t| t.libelle == 'C' } }

    it 'rejects a formula that references itself directly' do
      tdc_a.formule_expression = "{tdc#{tdc_a.stable_id}} + 1"
      expect(tdc_a).not_to be_valid
      expect(tdc_a.errors[:formule_expression]).to be_present
    end

    it 'rejects a 2-cycle (A → B → A)' do
      tdc_b.update_columns(options: tdc_b.options.merge('formule_expression' => "{tdc#{tdc_a.stable_id}} + 1"))
      tdc_a.formule_expression = "{tdc#{tdc_b.stable_id}} + 1"
      expect(tdc_a).not_to be_valid
      expect(tdc_a.errors[:formule_expression]).to be_present
    end

    it 'rejects a long cycle (A → B → C → A)' do
      tdc_b.update_columns(options: tdc_b.options.merge('formule_expression' => "{tdc#{tdc_c.stable_id}} + 1"))
      tdc_c.update_columns(options: tdc_c.options.merge('formule_expression' => "{tdc#{tdc_a.stable_id}} + 1"))
      tdc_a.formule_expression = "{tdc#{tdc_b.stable_id}} + 1"
      expect(tdc_a).not_to be_valid
      expect(tdc_a.errors[:formule_expression]).to be_present
    end

    it 'accepts a DAG (A → B → C, no cycle, dependencies respect position order)' do
      tdc_a.update_columns(options: tdc_a.options.merge('formule_expression' => '1 + 1'))
      tdc_b.update_columns(options: tdc_b.options.merge('formule_expression' => "{tdc#{tdc_a.stable_id}} + 1"))
      tdc_c.formule_expression = "{tdc#{tdc_b.stable_id}} + 1"
      expect(tdc_c).to be_valid
    end

    it 'accepts a formula referencing a non-formula field' do
      procedure_with_text = create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'F' },
      ])
      source_tdc = procedure_with_text.active_revision.types_de_champ_public.first
      formule_tdc = procedure_with_text.active_revision.types_de_champ_public.last
      formule_tdc.formule_expression = "{tdc#{source_tdc.stable_id}} * 2"
      expect(formule_tdc).to be_valid
    end

    it 'accepts a formula referencing system columns (no cycle possible)' do
      tdc_a.formule_expression = "ANNEE({dossier_depose_at})"
      expect(tdc_a).to be_valid
    end
  end

  # pf: Un champ formule converti en titre (éditeur ouvert sans le flag formule :
  # le type courant n'était pas proposé, le premier type de la liste a été enregistré)
  # garde son expression dans ses options. Le repasser en formule ne doit pas être
  # refusé pour « référence en avant » : la portée doit être évaluée comme pour une
  # formule, pas d'après l'ancien type lu dans la révision.
  describe 'retour au type formule d\'un champ qui a gardé son expression' do
    let(:procedure) {
      create(:procedure, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'Double' },
      ])
    }
    let(:revision) { procedure.draft_revision }
    let(:source_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Source' } }
    let(:formule_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Double' } }

    before do
      formule_tdc.update!(formule_expression: "{tdc#{source_tdc.stable_id}} * 2")
      formule_tdc.update_column(:type_champ, TypeDeChamp.type_champs.fetch(:header_section))
    end

    it 'accepte de redevenir une formule' do
      tdc = TypeDeChamp.find(formule_tdc.id)
      expect(tdc.type_champ).to eq('header_section')
      expect(tdc.formule_expression).to eq("{tdc#{source_tdc.stable_id}} * 2")

      tdc.type_champ = TypeDeChamp.type_champs.fetch(:formule)
      expect(tdc).to be_valid, tdc.errors.full_messages.join(', ')
    end
  end

  # pf: Une formule ne peut référencer que des TDC situés AVANT elle dans
  # le formulaire. L'éditeur frontend filtre déjà les variables proposées,
  # mais on verrouille au backend pour résister aux déplacements de TDC
  # qui transformeraient une référence valide en forward reference.
  describe 'forward reference detection' do
    let(:procedure) {
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source 1' },
        { type: :formule, libelle: 'Formule milieu' },
        { type: :integer_number, libelle: 'Source 2' },
      ])
    }
    let(:revision) { procedure.active_revision }
    let(:source1_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Source 1' } }
    let(:formule_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Formule milieu' } }
    let(:source2_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Source 2' } }

    it 'accepts a formula referencing a TDC that precedes it' do
      formule_tdc.formule_expression = "{tdc#{source1_tdc.stable_id}} * 2"
      expect(formule_tdc).to be_valid
    end

    it 'rejects a formula referencing a TDC that comes after it' do
      formule_tdc.formule_expression = "{tdc#{source2_tdc.stable_id}} * 2"
      expect(formule_tdc).not_to be_valid
      expect(formule_tdc.errors[:formule_expression]).to be_present
    end

    # pf: l'analyse unique voit une référence avec espaces de bord ({ tdcN }),
    # que l'ancienne extraction ignorait : elle est désormais contrôlée.
    it 'rejects a forward reference written with surrounding spaces' do
      formule_tdc.formule_expression = "{ tdc#{source2_tdc.stable_id} } + 1"
      expect(formule_tdc).not_to be_valid
      expect(formule_tdc.errors.of_kind?(:formule_expression, :forward_reference)).to be(true)
      expect(formule_tdc.formule_deps['champs']).to eq([source2_tdc.stable_id])
    end

    it 'accepts a formula referencing only system columns' do
      formule_tdc.formule_expression = "ANNEE({dossier_depose_at})"
      expect(formule_tdc).to be_valid
    end

    it 'rejects a formula mixing valid and forward references' do
      formule_tdc.formule_expression = "{tdc#{source1_tdc.stable_id}} + {tdc#{source2_tdc.stable_id}}"
      expect(formule_tdc).not_to be_valid
      expect(formule_tdc.errors[:formule_expression]).to be_present
    end

    # pf: Non-régression — l'éditeur propose les siblings antérieurs d'un même
    # bloc, la validation backend doit accepter cette référence (le bug
    # historique faisait diverger éditeur et validation, les siblings étaient
    # rejetés alors qu'ils étaient proposés).
    context 'formula in repetition referencing a sibling field' do
      let(:procedure) {
        create(:procedure, :published, types_de_champ_public: [
          {
            type: :repetition, libelle: 'Bloc', children: [
              { type: :integer_number, libelle: 'Sibling antérieur' },
              { type: :formule, libelle: 'Formule sibling' },
              { type: :integer_number, libelle: 'Sibling postérieur' },
            ],
          },
        ])
      }
      let(:sibling_before_tdc) { revision.types_de_champ.find { |t| t.libelle == 'Sibling antérieur' } }
      let(:sibling_after_tdc) { revision.types_de_champ.find { |t| t.libelle == 'Sibling postérieur' } }
      let(:formule_in_bloc_tdc) { revision.types_de_champ.find { |t| t.libelle == 'Formule sibling' } }

      it 'accepts a sibling that precedes the formula in the same row' do
        formule_in_bloc_tdc.formule_expression = "{tdc#{sibling_before_tdc.stable_id}} * 2"
        expect(formule_in_bloc_tdc).to be_valid
      end

      it 'rejects a sibling that follows the formula in the same row' do
        formule_in_bloc_tdc.formule_expression = "{tdc#{sibling_after_tdc.stable_id}} * 2"
        expect(formule_in_bloc_tdc).not_to be_valid
        expect(formule_in_bloc_tdc.errors[:formule_expression]).to be_present
      end
    end
  end

  # pf: garde-fou — un champ non booléen référencé tel quel comme condition
  # (NON({Liste}), ET({Texte}, ...), SI({Nombre}, ...)) est toujours truthy en
  # sémantique Ruby : la condition est constante, c'est une erreur d'admin
  # quasi certaine (cf. piège du select « Oui »/« Non »).
  describe 'non-boolean condition detection' do
    let(:procedure) {
      create(:procedure, :published, types_de_champ_public: [
        { type: :drop_down_list, libelle: 'Choix' },
        { type: :yes_no, libelle: 'OuiNon' },
        { type: :date, libelle: 'Echeance' },
        { type: :integer_number, libelle: 'Nombre' },
        { type: :formule, libelle: 'Formule' },
      ])
    }
    let(:revision) { procedure.active_revision }
    let(:choix_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Choix' } }
    let(:ouinon_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'OuiNon' } }
    let(:date_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Echeance' } }
    let(:nombre_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Nombre' } }
    let(:formule_tdc) { revision.types_de_champ_public.find { |t| t.libelle == 'Formule' } }

    def validate_with(expression)
      formule_tdc.formule_expression = expression
      formule_tdc.valid?
      formule_tdc
    end

    it 'rejects NON on a drop-down reference and names the field' do
      tdc = validate_with("NON({tdc#{choix_tdc.stable_id}})")
      expect(tdc.errors[:formule_expression]).to be_present
      expect(tdc.errors[:formule_expression].join).to include('Choix')
      expect(tdc.errors[:formule_expression].join).to include('NON')
    end

    # pf: l'exemple du message reprend une VRAIE option du select — suggérer
    # == "Oui" à l'admin d'un select « Fruits »/« Légumes » ne l'aiderait pas.
    it 'suggests a comparison with the first actual option of the drop-down' do
      choix_tdc.update!(drop_down_options: ['Fruits', 'Légumes'])
      tdc = validate_with("NON({tdc#{choix_tdc.stable_id}})")
      expect(tdc.errors[:formule_expression].join).to include('{Choix} == "Fruits"')
    end

    it 'suggests a numeric comparison for a number field' do
      tdc = validate_with("NON({tdc#{nombre_tdc.stable_id}})")
      expect(tdc.errors[:formule_expression].join).to include('{Nombre} > 0')
    end

    it 'rejects lowercase not on a drop-down reference' do
      tdc = validate_with("not({tdc#{choix_tdc.stable_id}})")
      expect(tdc.errors[:formule_expression]).to be_present
    end

    it 'rejects NON on a number reference (0 is truthy)' do
      tdc = validate_with("NON({tdc#{nombre_tdc.stable_id}})")
      expect(tdc.errors[:formule_expression]).to be_present
    end

    it 'rejects a bare non-boolean reference among ET arguments' do
      tdc = validate_with("ET({tdc#{choix_tdc.stable_id}}, {tdc#{nombre_tdc.stable_id}} > 3)")
      expect(tdc.errors[:formule_expression]).to be_present
    end

    it 'rejects a bare non-boolean reference as SI condition' do
      tdc = validate_with("SI({tdc#{choix_tdc.stable_id}}, \"a\", \"b\")")
      expect(tdc.errors[:formule_expression]).to be_present
      expect(tdc.errors[:formule_expression].join).to include('SI')
    end

    it 'rejects a nested misuse (SI(ET(...)))' do
      tdc = validate_with("SI(ET({tdc#{choix_tdc.stable_id}}, {tdc#{ouinon_tdc.stable_id}}), \"a\", \"b\")")
      expect(tdc.errors[:formule_expression]).to be_present
    end

    it 'accepts NON on a yes_no reference' do
      expect(validate_with("NON({tdc#{ouinon_tdc.stable_id}})")).to be_valid
    end

    it 'accepts NON on an explicit comparison' do
      expect(validate_with("NON({tdc#{choix_tdc.stable_id}} == \"Oui\")")).to be_valid
    end

    it 'accepts ET with comparisons and boolean references' do
      expect(validate_with("ET({tdc#{choix_tdc.stable_id}} == \"Oui\", {tdc#{ouinon_tdc.stable_id}})")).to be_valid
    end

    it 'accepts SI with a boolean reference as condition' do
      expect(validate_with("SI({tdc#{ouinon_tdc.stable_id}}, \"a\", \"b\")")).to be_valid
    end

    # pf: un champ date vide est passé nil (falsy) à Dentaku — NON({Date})
    # teste « date non renseignée », usage légitime qu'on ne bloque pas.
    it 'accepts NON on a date reference (emptiness test)' do
      expect(validate_with("NON({tdc#{date_tdc.stable_id}})")).to be_valid
    end

    it 'accepts a non-boolean reference outside a condition position' do
      expect(validate_with("SI({tdc#{ouinon_tdc.stable_id}}, {tdc#{choix_tdc.stable_id}}, \"b\")")).to be_valid
    end

    it 'accepts NON on a boolean formula reference' do
      choix_tdc.update!(type_champ: 'formule', formule_expression: '1 > 0')
      expect(choix_tdc.formule_output_type).to eq('boolean')
      expect(validate_with("NON({tdc#{choix_tdc.stable_id}})")).to be_valid
    end

    it 'rejects NON on a non-boolean formula reference' do
      choix_tdc.update!(type_champ: 'formule', formule_expression: '1 + 1')
      expect(choix_tdc.formule_output_type).to eq('number')
      tdc = validate_with("NON({tdc#{choix_tdc.stable_id}})")
      expect(tdc.errors[:formule_expression]).to be_present
    end
  end

  describe '#infer_output_type' do
    # pf: Dentaku ne type pas une référence de champ (Identifier → type nil) ;
    # SI prend le type de sa branche gauche. Sans résolution des références, un
    # SI dont les branches sont des champs texte retombait sur « number » et la
    # valeur texte s'affichait 0 (3899, « Pays d'origine », 08/12/2026).
    context 'avec un SI dont les branches sont des références de champ' do
      let(:procedure) do
        create(:procedure, types_de_champ_public: [
          { type: :drop_down_list, libelle: 'Provenance', options: ['Nouvelle-Zélande', 'Autre pays'] },
          { type: :pays, libelle: 'Pays de provenance' },
          { type: :integer_number, libelle: 'Quantité' },
          { type: :decimal_number, libelle: 'Poids' },
          { type: :commune_de_polynesie, libelle: 'Commune' },
          { type: :formule, libelle: 'Résultat' },
        ])
      end
      let(:revision) { procedure.draft_revision }
      let(:tdc) { revision.types_de_champ_public.find { _1.libelle == 'Résultat' } }
      let(:ref) { -> (libelle) { "{tdc#{revision.types_de_champ_public.find { _1.libelle == libelle }.stable_id}}" } }

      def type_infere(expression)
        tdc.formule_expression = expression
        expect(tdc).to be_valid, tdc.errors.full_messages.join(', ')
        tdc.formule_output_type
      end

      it 'infère string pour des branches texte' do
        expect(type_infere("SI(#{ref['Provenance']} == \"Autre pays\", #{ref['Pays de provenance']}, #{ref['Provenance']})")).to eq('string')
      end

      it 'infère number pour des branches numériques' do
        expect(type_infere("SI(#{ref['Quantité']} > 10, #{ref['Quantité']}, #{ref['Poids']})")).to eq('number')
      end

      it 'traverse les SI imbriqués' do
        expect(type_infere("SI(#{ref['Quantité']} > 10, SI(#{ref['Quantité']} > 20, #{ref['Provenance']}, \"moyen\"), \"petit\")")).to eq('string')
      end

      # pf: une référence {tdcN/chemin} ou une colonne système prend le type de
      # la colonne que l'évaluateur lira, seule ou en branche de SI.
      it 'infère string pour des branches {tdcN/chemin} texte' do
        ile = "{tdc#{revision.types_de_champ_public.find { _1.libelle == 'Commune' }.stable_id}/ile}"
        expect(type_infere(ile)).to eq('string')
        expect(type_infere("SI(#{ref['Quantité']} > 10, #{ile}, #{ile})")).to eq('string')
      end

      it 'infère number pour des branches {tdcN/chemin} numériques' do
        code_postal = "{tdc#{revision.types_de_champ_public.find { _1.libelle == 'Commune' }.stable_id}/code_postal}"
        expect(type_infere("SI(#{ref['Quantité']} > 10, #{code_postal}, \"\")")).to eq('number')
      end

      it 'donne le même type à une référence à chemin, nue ou en branche de SI' do
        code_postal = "{tdc#{revision.types_de_champ_public.find { _1.libelle == 'Commune' }.stable_id}/code_postal}"
        expect(type_infere(code_postal)).to eq('number')
      end

      it 'infère le type d\'une colonne système en branche de SI' do
        expect(type_infere("SI(#{ref['Quantité']} > 10, {dossier_state}, {dossier_state})")).to eq('string')
        expect(type_infere("SI(#{ref['Quantité']} > 10, {dossier_number}, {dossier_number})")).to eq('number')
      end

      it 'ne laisse pas un littéral vide en branche droite retyper un nombre lu par chemin' do
        expect(type_infere("SI(#{ref['Quantité']} > 10, {dossier_number}, \"\")")).to eq('number')
      end

      it 'garde le type d\'un littéral en branche gauche' do
        expect(type_infere("SI(#{ref['Quantité']} > 10, \"grand\", #{ref['Provenance']})")).to eq('string')
      end
    end

    context 'with arithmetic expression' do
      let(:expression) { '1 + 2' }

      it 'infers number' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('number')
      end
    end

    context 'with comparison' do
      let(:expression) { '{Montant} > 1000' }

      it 'infers boolean' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('boolean')
      end
    end

    context 'with logical function ET' do
      let(:expression) { 'ET({x} > 5, {x} < 100)' }

      it 'infers boolean' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('boolean')
      end
    end

    context 'with SI returning number' do
      let(:expression) { 'SI({x} > 0, 1, 0)' }

      it 'infers number (type of the true branch)' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('number')
      end
    end

    # pf: Bug — Dentaku type le nœud SI avec :numeric (type passé à add_function)
    # quel que soit le type des branches. Sans inspection des branches, une
    # formule retournant du texte serait stockée comme 'number' et la colonne
    # ferait `.to_f` sur la chaîne → "0.0".
    context 'with SI returning a string' do
      let(:expression) { 'SI({x} > 0, "OK", "KO")' }

      it 'infers string from the branches' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('string')
      end
    end

    context 'with SI returning a boolean' do
      let(:expression) { 'SI({x} > 0, true, false)' }

      it 'infers boolean from the branches' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('boolean')
      end
    end

    context 'with SI returning mixed types' do
      let(:expression) { 'SI({x} > 0, "OK", 0)' }

      it 'falls back to string (most permissive)' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('string')
      end
    end

    context 'with nested SI' do
      let(:expression) { 'SI({x} > 0, SI({y} > 0, "A", "B"), "C")' }

      it 'recursively infers string' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('string')
      end
    end

    context 'with date function AUJOURDHUI' do
      let(:expression) { 'AUJOURDHUI()' }

      it 'infers datetime' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('datetime')
      end
    end

    context 'with text function CONCATENER' do
      let(:expression) { 'CONCATENER("Bon", "jour")' }

      it 'infers string' do
        type_de_champ.valid?
        expect(type_de_champ.formule_output_type).to eq('string')
      end
    end

    context 'with blank expression' do
      let(:expression) { '' }

      it 'does not set output type' do
        formule_type_de_champ
        expect(type_de_champ.formule_output_type).to be_nil
      end
    end
  end

  # pf: Le storage d'une formule booléenne est "true"/"false" (cohérent avec
  # yes_no/checkbox). À l'affichage usager (vue dossier), on doit traduire en
  # "Oui"/"Non" comme YesNoTypeDeChamp. Pour les autres types, la valeur est
  # rendue brute par la base.
  describe '#champ_value (display layer)' do
    let(:dossier) { create(:dossier) }
    # pf: champ porteur d'une valeur donnée (comme ceux que pose la passe) :
    # on teste la mise en forme de cette valeur, pas son calcul.
    let(:champ) { Champs::FormuleChamp.new(dossier: dossier).mark_value_as_computed! }

    before do
      allow(champ).to receive(:type_de_champ).and_return(type_de_champ)
      type_de_champ.formule_output_type = output_type
    end

    context 'when formule_output_type is boolean' do
      let(:expression) { 'SI({x} > 0, true, false)' }
      let(:output_type) { 'boolean' }

      it 'displays "Oui" for stored "true"' do
        champ.value = 'true'
        expect(formule_type_de_champ.champ_value(champ)).to eq('Oui')
      end

      it 'displays "Non" for stored "false"' do
        champ.value = 'false'
        expect(formule_type_de_champ.champ_value(champ)).to eq('Non')
      end

      it 'displays empty for blank value' do
        champ.value = ''
        expect(formule_type_de_champ.champ_value(champ)).to be_blank
      end
    end

    context 'when formule_output_type is string' do
      let(:expression) { 'SI({x} > 0, "OK", "KO")' }
      let(:output_type) { 'string' }

      it 'displays the raw string value (no transformation)' do
        champ.value = '⚓ À QUAI 🚨'
        expect(formule_type_de_champ.champ_value(champ)).to eq('⚓ À QUAI 🚨')
      end
    end

    context 'when formule_output_type is number' do
      let(:expression) { '{x} * 2' }
      let(:output_type) { 'number' }

      it 'displays the raw number value (no transformation)' do
        champ.value = '42'
        expect(formule_type_de_champ.champ_value(champ)).to eq('42')
      end
    end

    context 'when formule_output_type is date' do
      let(:expression) { '{Date de naissance}' }
      let(:output_type) { 'date' }

      it 'formats ISO date as French human-readable' do
        champ.value = '1989-11-15'
        expect(formule_type_de_champ.champ_value(champ)).to eq('15 novembre 1989')
      end

      it 'falls back to raw value if not parseable' do
        champ.value = 'pas une date'
        expect(formule_type_de_champ.champ_value(champ)).to eq('pas une date')
      end
    end

    context 'when formule_output_type is datetime' do
      let(:expression) { 'MAINTENANT()' }
      let(:output_type) { 'datetime' }

      it 'formats ISO datetime with time' do
        champ.value = '2026-04-24T15:40:00+10:00'
        # format :long_with_time → "23 avril 2026 à 19:40" (fuseau de Tahiti)
        expect(formule_type_de_champ.champ_value(champ)).to match(/\d{1,2} \w+ \d{4} à \d{2}:\d{2}/)
      end
    end

    # pf: distinction entre formule plantée (nil) et formule retournant ""
    # intentionnellement (ex: SI(cond, "X", "")). La couche stockage les
    # distingue, la vue dossier aussi.
    describe 'distinction nil (formule plantée) vs "" (vide légitime)' do
      let(:expression) { 'STXT({Iban}, 1, 4)' }
      let(:output_type) { 'string' }

      it 'displays "—" marker when value is nil (compute failed)' do
        champ.value = nil
        expect(formule_type_de_champ.champ_value(champ)).to eq('—')
      end

      it 'displays empty when value is "" (legitimate empty result)' do
        champ.value = ''
        expect(formule_type_de_champ.champ_value(champ)).to eq('')
      end

      it 'export returns nil for both nil and "" (no marker in CSV)' do
        champ.value = nil
        expect(formule_type_de_champ.champ_value_for_export(champ)).to be_nil
        champ.value = ''
        expect(formule_type_de_champ.champ_value_for_export(champ)).to be_nil
      end
    end
  end

  describe '#estimated_fill_duration' do
    let(:expression) { '1 + 1' }
    let(:revision) { build(:procedure_revision) }

    it 'returns 0 seconds as formule fields are not fillable' do
      expect(formule_type_de_champ.estimated_fill_duration(revision)).to eq(0.seconds)
    end
  end

  # pf: formule_deps est un Hash structuré stocké dans options['formule_deps']
  # calculé à chaque validation. Il remplace les anciens flags booléens
  # clock_dependent / state_dependent (supprimés à l'étape F). Convention : clés absentes <=> false.
  describe 'formule_deps computation' do
    subject(:deps) do
      type_de_champ.valid?
      type_de_champ.options['formule_deps']
    end

    context 'with a single tdc reference' do
      let(:expression) { '{tdc42}' }

      it 'stores the stable_id in champs, no other keys' do
        expect(deps).to eq('champs' => [42])
      end
    end

    context 'with the legacy {123} format' do
      let(:expression) { '{123} + 1' }

      it "n'inscrit plus le format hérité {123} dans formule_deps" do
        expect(deps['champs']).to eq([])
      end
    end

    context 'with duplicate tdc references' do
      let(:expression) { '{tdc42} + {tdc78} + {tdc42}' }

      it 'deduplicates and sorts the stable_ids' do
        expect(deps['champs']).to eq([42, 78])
      end
    end

    # pf: les déclencheurs de recalcul des colonnes système sont déclarés dans
    # FormulaSystemColumns — has_state / has_identite en découlent.
    context 'with system columns' do
      {
        '{dossier_state}' => 'has_state',
        '{dossier_en_construction_at}' => 'has_state',
        '{individual_first_name}' => 'has_identite',
        '{self_mandataire_first_name}' => 'has_identite',
        '{self_for_tiers}' => 'has_identite',
        '{entreprise_siret}' => 'has_identite',
        '{etablissement_code_naf}' => 'has_identite',
      }.each do |expr, flag|
        context expr do
          let(:expression) { expr }

          it("sets #{flag}") { expect(deps[flag]).to be(true) }
        end
      end

      context 'with a frozen system column' do
        let(:expression) { 'ANNEE({self_created_at}) + {dossier_number}' }

        it 'sets no trigger flag' do
          expect(deps).to eq('champs' => [])
        end
      end
    end

    context 'with a path suffix in the tdc reference' do
      let(:expression) { '{tdc42/nom}' }

      it 'strips the path and stores only the stable_id' do
        expect(deps['champs']).to eq([42])
      end
    end

    # pf: étape D du chantier agrégat — une formule-agrégat référence un bloc
    # répétable via {tdc<bloc>} ou un de ses sous-champs via {tdc<bloc>/sub_<id>}.
    # Dans les deux cas, c'est le stable_id du BLOC qui doit être enregistré
    # comme dépendance (granularité bloc : toute modif d'une ligne ou ajout/
    # suppression recalcule l'agrégat). Le path /sub_<id> est ignoré comme
    # n'importe quel suffixe.
    context 'with a repetition aggregate reference {tdc<bloc>/sub_<id>}' do
      let(:expression) { 'SOMME({tdc100/sub_101})' }

      it 'stores the bloc stable_id (not the sub-champ)' do
        expect(deps['champs']).to eq([100])
      end
    end

    context 'with a bare bloc reference {tdc<bloc>}' do
      let(:expression) { 'NB({tdc100})' }

      it 'stores the bloc stable_id' do
        expect(deps['champs']).to eq([100])
      end
    end

    context 'mixing aggregate refs of the same bloc' do
      let(:expression) { 'SOMME({tdc100/sub_101}) - SOMME({tdc100/sub_102})' }

      it 'deduplicates to a single bloc dependency' do
        expect(deps['champs']).to eq([100])
      end
    end

    context 'with AUJOURDHUI() (clock function)' do
      let(:expression) { 'AUJOURDHUI() + DUREE_JOURS(7)' }

      it 'sets has_clock, no champs' do
        expect(deps['has_clock']).to be(true)
        expect(deps['champs']).to eq([])
      end
    end

    # pf: BUG cible de l'étape D — REGEX matche "AGE(" dans un littéral string,
    # l'AST ne le fait pas. Ce test garantit que la détection via l'AST est
    # correcte et que le regex naïf n'est PAS utilisé pour has_clock.
    context 'with AGE inside a string literal (not a function call)' do
      let(:expression) { 'CONCATENER("AGE(x) literal", {tdc42})' }

      it 'does not set has_clock (AGE inside string does not count)' do
        expect(deps).not_to have_key('has_clock')
      end

      it 'still captures the tdc reference' do
        expect(deps['champs']).to eq([42])
      end
    end

    context 'with a dossier state timestamp reference' do
      let(:expression) { '{dossier_depose_at}' }

      it 'sets has_state' do
        expect(deps['has_state']).to be(true)
        expect(deps['champs']).to eq([])
      end
    end

    context 'with individual identity reference' do
      let(:expression) { '{individual_last_name}' }

      it 'sets has_identite' do
        expect(deps['has_identite']).to be(true)
        expect(deps['champs']).to eq([])
      end
    end

    context 'with entreprise identity reference' do
      let(:expression) { '{entreprise_siret}' }

      it 'sets has_identite' do
        expect(deps['has_identite']).to be(true)
        expect(deps['champs']).to eq([])
      end
    end

    context 'with mixed champ reference, clock function, no state/identite' do
      let(:expression) { 'SI(AGE({tdc42}) > 18, "OK", "KO")' }

      it 'captures champ and clock, but not state or identite' do
        expect(deps['champs']).to eq([42])
        expect(deps['has_clock']).to be(true)
        expect(deps).not_to have_key('has_state')
        expect(deps).not_to have_key('has_identite')
      end
    end

    # pf: non-régression — Dentaku::AST::Negation stocke son opérande dans @node,
    # pas dans :left/:right. Sans le guard :node, -AGE({tdc42}) retournait
    # has_clock=false (enfant ignoré silencieusement).
    context 'with clock function nested under a Negation node' do
      let(:expression) { '-AGE({tdc42}) + 100' }

      it 'detects clock function nested under a Negation node' do
        expect(deps['has_clock']).to be(true)
      end
    end

    context 'with blank expression' do
      let(:expression) { '' }

      it 'stores only the champs key with empty array' do
        expect(deps).to eq('champs' => [])
      end
    end

    # pf: non-régression — formule_deps doit couvrir les cas has_clock et has_state
    # (les anciens flags clock_dependent / state_dependent ont été supprimés à l'étape F).
    context 'non-regression: formule_deps covers clock and state detection' do
      context "AUJOURDHUI() sets has_clock" do
        let(:expression) { 'AUJOURDHUI()' }

        it "sets formule_deps['has_clock'] to true" do
          type_de_champ.valid?
          expect(type_de_champ.formule_deps&.[]('has_clock')).to be(true)
        end
      end

      context "dossier timestamp reference sets has_state" do
        let(:expression) { '{dossier_en_instruction_at}' }

        it "sets formule_deps['has_state'] to true" do
          type_de_champ.valid?
          expect(type_de_champ.formule_deps&.[]('has_state')).to be(true)
        end
      end

      context 'no clock, no state' do
        let(:expression) { '1 + 1' }

        it "does not set formule_deps['has_clock']" do
          type_de_champ.valid?
          expect(type_de_champ.formule_deps).not_to have_key('has_clock')
        end

        it "does not set formule_deps['has_state']" do
          type_de_champ.valid?
          expect(type_de_champ.formule_deps).not_to have_key('has_state')
        end
      end
    end
  end

  # pf: invariant de durabilité — les symboles de CLOCK_FUNCTION_NAMES doivent
  # correspondre à des fonctions effectivement enregistrées dans le calculateur
  # Dentaku. Ce test échouera si une fonction est renommée ou supprimée sans
  # mettre à jour la constante, signalant que le discriminant class.name.is_a?(Symbol)
  # n'est plus fiable pour cette fonction.
  describe 'CLOCK_FUNCTION_NAMES invariant' do
    it 'all clock function names are registered in the Dentaku calculator' do
      calc = FormulaLanguage.calculator
      registry = calc.instance_variable_get(:@function_registry)
      TypesDeChamp::FormuleTypeDeChamp::CLOCK_FUNCTION_NAMES.each do |sym|
        klass = registry.get(sym)
        expect(klass).not_to be_nil, "#{sym} is listed in CLOCK_FUNCTION_NAMES but not registered in the calculator"
        expect(klass.name).to eq(sym), "#{sym} registered class name mismatch: expected #{sym.inspect}, got #{klass.name.inspect}"
      end
    end
  end
end
