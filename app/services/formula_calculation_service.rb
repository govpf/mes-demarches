
# frozen_string_literal: true

class FormulaCalculationService
  class InvalidFieldReferenceError < StandardError; end

  # pf: value_overrides permet de passer des valeurs fraîchement calculées
  # pour la transitivité (A → B → C) sans dépendre du cache AR du dossier.
  # Hash { stable_id => value_string }
  def initialize(dossier, locale: I18n.locale, value_overrides: {})
    @dossier = dossier
    @locale = locale
    @calculator = FormulaLanguage.calculator
    @procedure = dossier.procedure
    @revision = dossier.revision
    @value_overrides = value_overrides
  end

  def compute_value(formule_champ)
    return '' if formule_champ.type_de_champ.formule_expression.blank?

    expression = formule_champ.type_de_champ.formule_expression
    @formula_champ = formule_champ
    @row_id = formule_champ.row_id
    @resolver = FormulaColumnResolver.new(@revision, row_id: @row_id)
    # pf: valeurs passées à Dentaku comme variables plutôt qu'injectées dans
    # la chaîne d'expression — évite tout problème d'échappement (guillemets,
    # backslashes) dans les champs texte.
    @variables = {}
    @var_counter = 0
    # pf: cache value→nom de variable pour dédoublonner les références multiples
    # à la même source dans une expression. Sans ce cache, register_variable
    # ajoutait une nouvelle entrée à chaque appel — ex: SUBSTITUE({tdc683},...)
    # apparaissant 4 fois créait 4 variables identiques dans @variables.
    @value_to_var = {}

    # pf: La détection de référence circulaire est faite STATIQUEMENT à la
    # validation du TDC formule (cf. FormuleTypeDeChamp#validate_expression
    # → circular_reference?). Un cycle est une propriété intrinsèque du
    # graphe de TDCs de la révision, pas du dossier ou des valeurs : pas
    # besoin de la re-vérifier à chaque compute. Avant ce déplacement, le
    # check runtime déclenchait `all_champs` (= project_champs cascade qui
    # recompute toutes les formules en draft revision) à chaque calcul.

    # Resolve field references using columns
    resolved_expression = resolve_column_references(expression)

    # Calculate with Dentaku
    result = @calculator.evaluate(resolved_expression, @variables)

    # pf: Dentaku.evaluate retourne nil silencieusement quand l'évaluation
    # échoue (type mismatch, fonction inconnue, source manquante, etc.).
    # On propage ce nil jusqu'à la couche de stockage pour le distinguer
    # d'une string vide légitime (ex: SI(cond, "X", "")). À l'affichage,
    # nil → marker "—", "" → vide. Permet aussi de retirer la validation
    # presence qui bloquait inutilement le dépôt.
    return nil if result.nil?

    # Format result
    format_result(result)
  rescue InvalidFieldReferenceError => e
    "Erreur : champ '#{e.message}' introuvable"
  rescue Dentaku::ParseError, Dentaku::TokenizerError => e
    "Erreur de syntaxe : #{FormulaLanguage.translate_error(e)}"
  rescue Dentaku::UnboundVariableError => e
    FormulaLanguage.translate_error(e)
  rescue StandardError => e
    "Erreur de calcul : #{e.message}"
  end

  private

  def resolve_column_references(expression)
    # New method using FormulaColumnResolver for column-based formulas
    # Supports: {tdc456}, {dossier_number}, {tdc456/date_de_naissance}, etc.
    FormulaReferences.gsub(expression) do |ref, _match|
      reference = ref.raw

      # New column-based resolution
      column, path = @resolver.resolve_with_path(reference)

      # pf: Blocs répétables — agrégation hors bloc (chantier formule-agrégat).
      # Dentaku 3.5.4 supporte SUM/COUNT/MAX/MIN/AVG sur arrays bindings.
      # Le binding {bloc} reçoit la liste des row_ids (suffit pour COUNT) ;
      # {bloc/sub} reçoit un array de scalaires type-aware.
      case column
      when FormulaColumnResolver::RepetitionRef
        next register_variable(extract_repetition_row_ids(column.bloc_tdc))
      when FormulaColumnResolver::RepetitionSubChampRef
        next register_variable(extract_repetition_values(column.bloc_tdc, column.sub_tdc))
      end

      if column.nil?
        raise InvalidFieldReferenceError, reference
      end

      value = extract_column_value(column, path)
      register_variable(format_value_for_dentaku(value, column.type))
    end
  end

  # pf: Renvoie l'array des row_ids VIVANTS du bloc — utilisé pour COUNT/NB({bloc}).
  # On lit les RepetitionChamps (un par row, créé dès repetition_add_row) en
  # excluant les lignes supprimées : repetition_remove_row fait discard! sur le
  # RepetitionChamp de la ligne (cf. repetition_row_ids qui filtre aussi
  # !discarded?). Plus fiable que de passer par les sous-champs (qui n'existent
  # que si l'usager les a saisis — un row vide n'aurait sinon aucun champ).
  def repetition_live_row_ids(bloc_tdc)
    all_champs
      .filter { |c| c.stable_id == bloc_tdc.stable_id && c.row_id.present? && !c.discarded? }
      .map(&:row_id)
      .uniq
  end

  def extract_repetition_row_ids(bloc_tdc)
    repetition_live_row_ids(bloc_tdc)
  end

  # pf: Renvoie l'array des valeurs (type-aware) d'un sous-champ pour toutes les
  # lignes VIVANTES du bloc. On filtre par les row_ids vivants : quand une ligne
  # est supprimée, c'est son RepetitionChamp qui est discardé, pas le sous-champ
  # lui-même — il faut donc l'exclure via la liste des lignes vivantes.
  # Les valeurs nil sont filtrées pour éviter qu'une ligne incomplète n'écrase
  # une agrégation (SUM, MAX) — cohérent avec les agrégateurs SQL et avec
  # format_result qui rend nil sur array vide (ex: MAX).
  def extract_repetition_values(bloc_tdc, sub_tdc)
    # pf: les sous-champs ne sont jamais discardés individuellement (seul le
    # RepetitionChamp de la ligne l'est) — le filtre par live_row_ids suffit à
    # exclure les lignes supprimées. (discarded? n'est d'ailleurs défini que sur
    # RepetitionChamp, pas sur les sous-champs.)
    live_row_ids = repetition_live_row_ids(bloc_tdc)

    # pf: cas d'un sous-champ FORMULE-LIGNE. Son Champ n'est pas forcément
    # persisté (formule_champs_for_tdc fait `return [] if tdc.child?` — la
    # cascade ne crée pas les champs formule enfants ; en preview ils n'existent
    # que matérialisés dans project_champs). On NE peut PAS lire project_champs
    # ici (récursion : ça recalculerait la formule-agrégat courante). On calcule
    # donc la formule-ligne à la volée pour chaque ligne : elle ne référence que
    # ses siblings de même ligne, qui SONT persistés dans all_champs.
    if sub_tdc.formule?
      return live_row_ids.sort.filter_map do |row_id|
        value = compute_line_formula_value(sub_tdc, row_id)
        next nil if value.blank?
        coerce_formule_output(value, sub_tdc.formule_output_type)
      end
    end

    live_row_ids_set = live_row_ids.to_set
    rows_champs = all_champs
      .filter { |c| c.row_id.present? && c.stable_id == sub_tdc.stable_id && live_row_ids_set.include?(c.row_id) }
      .sort_by(&:row_id)

    rows_champs.filter_map { |champ| coerce_repetition_champ_value(champ, sub_tdc) }
  end

  # pf: Calcule la valeur d'une formule-ligne pour une row donnée, sans dépendre
  # d'un Champ persisté. Réutilise un Champ existant si présent, sinon en build
  # un in-memory. Un service dédié (scopé sur le row via compute_value → @row_id)
  # résout les siblings de la ligne depuis all_champs (valeurs par ligne).
  #
  # pf: on NE propage PAS @value_overrides : il est keyé par stable_id (row-aveugle),
  # donc l'override d'un sous-champ d'UNE ligne (ex: Prix HT row1 = 150 fraîchement
  # modifié) fuirait sur TOUTES les lignes et corromprait l'agrégat (row2 calculerait
  # avec 150 au lieu de sa propre valeur). Les valeurs par ligne sont lues fraîches
  # depuis all_champs (sources persistées). La limitation per-row de value_overrides
  # est ce que la refonte « passe accumulante » (keyée par (stable_id, row_id))
  # résoudra proprement — cf. docs/superpowers/specs/2026-05-28-formule-passe-accumulante-design.md.
  def compute_line_formula_value(sub_tdc, row_id)
    champ = all_champs.find { |c| c.stable_id == sub_tdc.stable_id && c.row_id == row_id }
    champ ||= sub_tdc.build_champ(dossier: @dossier, row_id:, stream: @dossier.stream)
    self.class.new(@dossier, locale: @locale).compute_value(champ)
  end

  # pf: Conversion typée d'un champ sous-TDC vers le type Ruby attendu par
  # Dentaku. Distincte de format_value_for_dentaku (qui prend un type Column,
  # pas type_champ). Retourne nil pour les champs vides afin d'être filtrés
  # par filter_map dans extract_repetition_values.
  def coerce_repetition_champ_value(champ, tdc)
    return nil if champ.value.blank?

    case tdc.type_champ
    when 'integer_number'
      champ.value.to_i
    when 'decimal_number', 'number'
      champ.value.to_f
    when 'date'
      Date.parse(champ.value) rescue nil
    when 'datetime'
      DateTime.parse(champ.value) rescue nil
    when 'yes_no'
      champ.value == 'true'
    when 'checkbox'
      champ.value == 'on'
    when 'formule'
      # pf: un sous-champ formule stocke un résultat en string ; on coerce selon
      # son type de sortie inféré pour que SOMME/MOYENNE/MAX… sur une colonne
      # formule fonctionnent (sinon "1000" reste une string → SOMME = 0).
      coerce_formule_output(champ.value, tdc.formule_output_type)
    else
      champ.value.to_s
    end
  end

  def coerce_formule_output(value, output_type)
    case output_type
    when 'number'
      value.match?(/\A-?\d+\z/) ? value.to_i : value.to_f
    when 'boolean'
      value == Champs::BooleanChamp::TRUE_VALUE
    when 'date'
      Date.parse(value) rescue nil
    when 'datetime'
      DateTime.parse(value) rescue nil
    else # 'string' ou nil
      value.to_s
    end
  end

  # pf: enregistre une valeur sous un nom de variable unique et retourne
  # ce nom pour injection dans l'expression Dentaku. Dentaku recevra la
  # valeur native (String, Integer, Float) via son hash de variables,
  # sans sérialisation/parsing intermédiaire.
  #
  # Dédoublonnage : si la même valeur est référencée plusieurs fois dans
  # l'expression (ex: {tdc683} apparaît 4 fois), on réutilise le nom de
  # variable déjà enregistré au lieu d'en créer un nouveau. Bénéfice :
  # @variables reste compact, et Dentaku peut potentiellement memoizer les
  # sous-AST identiques sur la même variable.
  def register_variable(value)
    @value_to_var ||= {}
    return @value_to_var[value] if @value_to_var.key?(value)

    @var_counter ||= 0
    @var_counter += 1
    name = "__formula_var_#{@var_counter}__"
    @variables[name] = value
    @value_to_var[value] = name
    name
  end

  def extract_column_value(column, path)
    if column.dossier_column?
      column.value(@dossier)
    elsif column.champ_column?
      # pf: Prioriser les value_overrides pour la transitivité
      if path == :value && @value_overrides.key?(column.stable_id)
        return @value_overrides[column.stable_id]
      end

      # pf: référence à une AUTRE formule-ligne de la même ligne (ex. Montant réel
      # = MIN(Montant théorique, Plafond)). Les formules-ligne ne sont jamais
      # persistées (formule_champs_for_tdc : return [] if tdc.child?) : on la
      # recalcule à la volée pour la ligne courante au lieu de lire nil → 0.
      # Pas de récursion infinie : une formule ne référence que des champs qui
      # la précèdent (forward_reference).
      if path == :value && @row_id.present? && (line_formula = line_formula_champ(column.stable_id))
        return column.value(line_formula)
      end

      champ = find_champ_by_stable_id_and_row(column.stable_id, @row_id)

      # pf: référence à une formule RACINE jamais calculée : Champ absent, ou
      # présent sans valeur (formule constante ou ajoutée à la révision après la
      # création du dossier, qu'aucune source n'a déclenchée). Une cascade ciblée
      # (refresh_formulas_after) ne la recalcule pas : sans ce repli on lisait
      # nil → 0 (ex. MIN({Montant}, {Plafond}) = 0). On la calcule à la volée,
      # comme pour une formule-ligne.
      if path == :value && (champ.nil? || champ.read_attribute(:value).blank?) &&
          (root_formula = unmaterialized_root_formula_champ(column.stable_id))
        return column.value(root_formula)
      end

      if champ.nil?
        return nil
      end

      if path == :value
        column.value(champ)
      else
        # Sub-property (DN date_de_naissance, referentiel/Commune, etc.)
        # Use the column's typed_value to extract the JSON path
        if column.is_a?(Columns::JSONPathColumn)
          column.send(:typed_value, champ)
        elsif column.is_a?(Columns::LinkedDropDownColumn)
          column.value(champ)
        else
          nil
        end
      end
    else
      nil
    end
  end

  # pf: Champ in-memory portant la valeur recalculée de la formule-ligne
  # `stable_id` pour la ligne courante, ou nil si `stable_id` n'est pas une
  # formule-ligne. Le Champ sert uniquement à passer par column.value pour
  # garder le typage habituel d'une référence de formule.
  def line_formula_champ(stable_id)
    tdc = @revision.types_de_champ.find { |t| t.stable_id == stable_id }
    return nil unless tdc&.formule? && tdc.child?(@revision)

    tdc.build_champ(dossier: @dossier, row_id: @row_id, stream: @dossier.stream).tap do |champ|
      champ.value = compute_line_formula_value(tdc, @row_id)
    end
  end

  def format_value_for_dentaku(value, type)
    case type
    when :integer
      value.present? ? value.to_i : 0
    when :decimal
      # pf: une formule de type 'number' qui retourne un entier (ex: ARRONDI(x, 0)
      # → Integer 3 → stocké "3") doit rester Integer quand elle est référencée
      # par une autre formule, sinon CONCATENER("00", {tdc_A}, "000") ressort
      # "003.0000" parce qu'un Float 3.0 est injecté dans Dentaku.
      # La value reçue peut être String ("3.7"), Float (4.0 après cast colonne)
      # ou Integer — on normalise vers Integer quand la valeur est sans partie
      # décimale, Float sinon.
      return 0 if value.blank?
      case value
      when Integer then value
      when Float, BigDecimal then value % 1 == 0 ? value.to_i : value.to_f
      else
        s = value.to_s
        Integer(s, exception: false) || s.to_f
      end
    when :boolean
      # pf: on passe des booléens natifs à Dentaku (pas 0/1) pour que le
      # typage soit préservé jusqu'à format_result. Une formule `{CaseACocher}`
      # doit rendre "true"/"false" (affiché Oui/Non), pas "1"/"0".
      # Pour l'arithmétique, l'utilisateur doit écrire explicitement
      # `SI({CaseACocher}, 1, 0)` — pas de conversion implicite boolean→number
      # (cohérent avec un langage fonctionnel, Dentaku lève une erreur claire
      # sur `true + 1`).
      # Attention : en Ruby la string "false" est truthy, donc on teste
      # explicitement les valeurs plutôt que de faire `value ? true : false`.
      case value
      when true, Champs::BooleanChamp::TRUE_VALUE then true
      when false, Champs::BooleanChamp::FALSE_VALUE then false
      end
    when :date
      # pf: on passe un objet Date natif à Dentaku plutôt qu'un timestamp.
      # Permet l'usage direct des fonctions natives (DURATION) et custom
      # (AUJOURDHUI, AGE, ANNEE, ...) ainsi que les opérateurs Date ± Date
      # (retourne jours) et Date ± Duration (retourne Date).
      value.present? ? Date.parse(value.to_s) : nil
    when :datetime
      value.present? ? DateTime.parse(value.to_s) : nil
    when :enums
      # pf: choix multiple — on passe l'Array natif (comme les bindings agrégat
      # de bloc répétable) et non sa sérialisation, pour que CONTIENT, NB et
      # JOINDRE opèrent sur les options cochées. Rétro-compatible : Dentaku
      # stringifie à la demande, donc CHERCHE, CONCATENER et la référence nue
      # `{champ}` continuent de voir `["Vélo", "Bus"]`.
      #
      # coerce_to_list (et pas Array()) parce que la valeur n'est pas toujours
      # déjà parsée : la cascade injecte `champ.value` brut via seed_overrides
      # (cf. refresh_formulas_after), donc la sérialisation JSON telle que
      # stockée en base, qui court-circuite le parsing de la colonne.
      return [] if value.blank?

      FormulaLanguage.coerce_to_list(value).map(&:to_s)
    else
      # pf: text, enum ou inconnu — conservé tel quel (String). Pour faire
      # des maths sur un champ textuel, utiliser explicitement VALEUR({champ}).
      value.to_s
    end
  rescue StandardError
    # pf: pour les dates, on ne peut pas retourner 0 (type incompatible avec
    # l'arithmétique Date). Retourner nil laisse Dentaku propager silencieusement.
    case type
    when :date, :datetime then nil
    else 0
    end
  end

  # pf: Champ in-memory portant la valeur calculée de la formule racine
  # `stable_id`, ou nil si `stable_id` n'est pas une formule hors répétition.
  # Les overrides (keyés par stable_id, sans ambiguïté hors répétition) sont
  # propagés pour garder la transitivité. Pas de récursion infinie : une formule
  # ne référence que des champs qui la précèdent (forward_reference).
  def unmaterialized_root_formula_champ(stable_id)
    tdc = @revision.types_de_champ.find { |t| t.stable_id == stable_id }
    return nil unless tdc&.formule? && !tdc.child?(@revision)

    tdc.build_champ(dossier: @dossier, row_id: nil, stream: @dossier.stream).tap do |champ|
      champ.value = self.class.new(@dossier, locale: @locale, value_overrides: @value_overrides).compute_value(champ)
    end
  end

  def find_champ_by_stable_id_and_row(stable_id, row_id)
    # Find champ with automatic precedence: current row first, then parent fallback
    # Optimized to avoid double scan when row_id == nil
    champ_in_row = all_champs.find { |c| c.stable_id == stable_id && c.row_id == row_id }
    return champ_in_row if champ_in_row || row_id.nil?

    # Fallback: search in parent fields (row_id == nil)
    all_champs.find { |c| c.stable_id == stable_id && c.row_id.nil? }
  end

  def all_champs
    # pf: Lookup direct sur la collection au lieu de matérialiser via project_champs.
    # project_champs_*_all itère tous les TDC de la révision et appelle project_champ
    # pour chacun, ce qui :
    #   - construit en mémoire un Champ vide pour chaque TDC sans champ persisté
    #     (utile à l'affichage admin, inutile au calcul de formule),
    #   - en draft revision, recalcule chaque champ formule via project_champ
    #     (cascade O(N TDC) déclenchée pour calculer UNE formule).
    #
    # Sémantique buffer+main : quand le dossier est sur user:buffer, un Champ
    # source non modifié par l'usager n'a PAS de version buffer (il vit
    # uniquement sur main). Pour pouvoir résoudre les références dans une
    # formule, on doit voir buffer ET main, avec le buffer prioritaire pour le
    # même public_id. C'est la sémantique de DossierChampsConcern#champs_on_stream
    # qu'on reproduit ici pour la LECTURE (le service est utilisé pour calculer,
    # pas pour décider du stream de persistence — c'est compute_formulas_in_order
    # qui s'en charge avec un filtre strict par stream).
    #
    # Pour les formules amont (transitivité), la valeur est lue via @value_overrides
    # par compute_formulas_in_order avant même d'arriver dans all_champs.
    # pf: vaut pour les deux buffers (usager et instructeur, upstream 2025-12-08-01),
    # comme champs_on_stream.
    @all_champs ||= if @dossier.stream.in?([Champ::USER_BUFFER_STREAM, Champ::INSTRUCTEUR_BUFFER_STREAM])
      buffer_champs = @dossier.champs.filter { |c| c.stream == @dossier.stream }
      main_champs = @dossier.champs.filter { |c| c.stream == Champ::MAIN_STREAM }
      (buffer_champs + main_champs).uniq(&:public_id)
    else
      @dossier.champs.filter { |c| c.stream == @dossier.stream }
    end
  end

  def format_result(result)
    case result
    when Integer
      result.to_s
    when Rational
      # pf: Retour de "Date - Date" = jours (Rational exact). On rend
      # l'entier quand c'est entier (Date - Date), le flottant sinon
      # (DateTime - DateTime = jours avec partie fractionnaire).
      result.denominator == 1 ? result.to_i.to_s : result.to_f.to_s
    when Float, BigDecimal
      # Si pas de partie décimale, convertir en entier
      if result % 1 == 0
        result.to_i.to_s
      else
        # Enlever les zéros inutiles à la fin
        result.to_s.sub(/\.?0+$/, '')
      end
    when TrueClass, FalseClass
      # pf: storage aligné avec les champs yes_no/checkbox (Champs::BooleanChamp).
      # Permet une interop propre avec GraphQL/Lexpol et le moteur de conditions.
      # Pour utiliser un booléen en arithmétique (ex: SOMME des vrais), passer
      # explicitement par SI({formule_bool}, 1, 0).
      result ? 'true' : 'false'
    when Date, DateTime, Time
      # pf: Retour de AUJOURDHUI(), MAINTENANT(), ou arithmétique Date ± Duration.
      # Sérialisation ISO 8601 (cohérent avec le stockage natif des champs Date).
      result.iso8601
    when Array
      # pf: liste vide (choix multiple non coché, bloc répétable sans ligne) →
      # chaîne vide plutôt que "[]", qui s'afficherait tel quel à l'usager.
      # Liste non vide → sérialisation Ruby, inchangée (`["Vélo", "Bus"]`).
      result.empty? ? '' : result.to_s
    else
      result.to_s
    end
  end
end
