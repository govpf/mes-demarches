# frozen_string_literal: true

# pf: évaluation d'une expression de formule. Les références sont résolues en
# colonnes, puis leurs valeurs sont demandées au lecteur (FormulaPass), qui
# porte l'accumulateur des formules déjà calculées et les champs du dossier.
class FormulaCalculationService
  class InvalidFieldReferenceError < StandardError; end

  # pf: resolver fourni par la passe, pour n'en construire qu'un par passe.
  def initialize(dossier, resolver: nil)
    @dossier = dossier
    @resolver = resolver
    @calculator = FormulaLanguage.calculator
  end

  # Façade : calcule une formule avec une passe dédiée, sans rien enregistrer.
  # pf: plus aucun appelant dans l'application (la lecture passe par
  # Champs::FormuleChamp#value et Dossier#formula_pass) ; point d'entrée des
  # specs du langage (formula_calculation_service_spec…).
  def compute_value(formule_champ)
    FormulaPass.new(@dossier).compute(formule_champ)
  end

  # pf: La détection de référence circulaire est faite STATIQUEMENT à la
  # validation du TDC formule (cf. FormuleTypeDeChamp#validate_expression
  # → circular_reference?). Un cycle est une propriété intrinsèque du
  # graphe de TDCs de la révision, pas du dossier ou des valeurs : pas
  # besoin de la re-vérifier à chaque calcul.
  def evaluate(expression, row_id:, reader:)
    # pf: valeurs passées à Dentaku comme variables plutôt qu'injectées dans
    # la chaîne d'expression — évite tout problème d'échappement (guillemets,
    # backslashes) dans les champs texte. Variables locales à l'appel : une
    # lecture peut lancer le calcul d'une formule amont (évaluation imbriquée).
    variables = {}
    names_by_value = {}
    resolved_expression = FormulaReferences.gsub(expression) do |ref, _match|
      variable_name(variables, names_by_value, read(ref.raw, row_id, reader))
    end

    result = @calculator.evaluate(resolved_expression, variables)

    # pf: Dentaku.evaluate retourne nil silencieusement quand l'évaluation
    # échoue (type mismatch, fonction inconnue, source manquante, etc.).
    # On propage ce nil jusqu'à la couche de stockage pour le distinguer
    # d'une string vide légitime (ex: SI(cond, "X", "")). À l'affichage,
    # nil → marker "—", "" → vide. Permet aussi de retirer la validation
    # presence qui bloquait inutilement le dépôt.
    return nil if result.nil?

    FormulaValues.format_result(result)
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

  # Supports: {tdc456}, {dossier_number}, {tdc456/date_de_naissance}, etc.
  def read(reference, row_id, reader)
    column, path = resolver.resolve_with_path(reference)

    # pf: Blocs répétables — agrégation hors bloc (chantier formule-agrégat).
    # Dentaku 3.5.4 supporte SUM/COUNT/MAX/MIN/AVG sur arrays bindings.
    # Le binding {bloc} reçoit la liste des row_ids (suffit pour COUNT) ;
    # {bloc/sub} reçoit un array de scalaires type-aware.
    case column
    when FormulaColumnResolver::RepetitionRef
      reader.read_rows(column.bloc_tdc)
    when FormulaColumnResolver::RepetitionSubChampRef
      reader.read_sub_values(column.bloc_tdc, column.sub_tdc)
    when nil
      raise InvalidFieldReferenceError, reference
    else
      reader.read_reference(column, path, row_id:)
    end
  end

  # pf: nom de variable Dentaku d'une valeur. Dédoublonnage : si la même
  # valeur est référencée plusieurs fois dans l'expression (ex: {tdc683}
  # apparaît 4 fois), on réutilise le nom déjà enregistré au lieu d'en créer
  # un nouveau — les variables restent compactes.
  def variable_name(variables, names_by_value, value)
    names_by_value[value] ||= "__formula_var_#{variables.size + 1}__".tap { variables[_1] = value }
  end

  def resolver
    @resolver ||= FormulaColumnResolver.new(@dossier.revision)
  end
end
