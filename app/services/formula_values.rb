# frozen_string_literal: true

# pf: typage des valeurs injectées dans le langage de formule et mise en forme
# des résultats pour le stockage. Sans état, indépendant du dossier.
module FormulaValues
  BOOLEAN_TRUE_VALUES = [Champs::BooleanChamp::TRUE_VALUE, 'on', '1'].freeze

  # pf: Conversion typée d'un champ sous-TDC vers le type Ruby attendu par
  # Dentaku. Distincte de typed (qui prend un type Column,
  # pas type_champ). Retourne nil pour les champs vides, que
  # FormulaPass#read_sub_values écarte ; `false` est une valeur, pas un vide.
  def self.typed_row_value(champ, tdc)
    return missing_row_value(tdc) if champ.nil? || champ.value.blank?

    case tdc.type_champ
    when 'integer_number'
      champ.value.to_i
    when 'decimal_number', 'number'
      champ.value.to_f
    when 'date'
      Date.parse(champ.value) rescue nil
    when 'datetime'
      DateTime.parse(champ.value) rescue nil
    when 'yes_no', 'checkbox'
      # pf: les deux stockent 'true' / 'false' (Champs::BooleanChamp) ; 'on' et '1'
      # sont acceptés comme dans Columns::ChampColumn#parse_boolean
      champ.value.in?(BOOLEAN_TRUE_VALUES)
    when 'formule'
      # pf: un sous-champ formule stocke un résultat en string ; on coerce selon
      # son type de sortie inféré pour que SOMME/MOYENNE/MAX… sur une colonne
      # formule fonctionnent (sinon "1000" reste une string → SOMME = 0).
      typed_formula_output(champ.value, tdc.formule_output_type)
    else
      champ.value.to_s
    end
  end

  # pf: valeur d'une ligne dont le sous-champ est absent ou vide. Une case
  # jamais touchée est décochée (même règle que pour les conditions, cf.
  # Champs::CheckboxChamp#blank_for_condition?) ; tout autre champ vide est
  # ignoré par l'agrégat.
  def self.missing_row_value(tdc)
    tdc.type_champ == 'checkbox' ? false : nil
  end

  def self.typed_formula_output(value, output_type)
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

  def self.typed(value, type)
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
      # typage soit préservé jusqu'à FormulaValues.format_result. Une formule `{CaseACocher}`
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
      # déjà parsée : elle peut arriver comme la sérialisation JSON telle que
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

  def self.format_result(result)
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
