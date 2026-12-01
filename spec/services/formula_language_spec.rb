# frozen_string_literal: true

describe FormulaLanguage do
  describe '.translate_error' do
    it 'translates undefined function in French' do
      error = begin
        described_class.calculator.evaluate!('FOO(1)')
              rescue Dentaku::ParseError => e
                e
      end
      expect(described_class.translate_error(error)).to eq("La fonction 'foo' n'existe pas")
    end

    it 'translates unbalanced parenthesis in French' do
      error = begin
        described_class.calculator.evaluate!('(1+2')
              rescue Dentaku::TokenizerError => e
                e
      end
      expect(described_class.translate_error(error)).to eq("Trop de parenthèses ouvrantes '('")
    end

    it 'translates too few operands in French with readable operator symbol' do
      error = begin
        described_class.calculator.evaluate!('1 +')
              rescue Dentaku::ParseError => e
                e
      end
      msg = described_class.translate_error(error)
      expect(msg).to include("manque d'arguments")
      expect(msg).to include("'+'")
      expect(msg).not_to include('Dentaku::AST')
      expect(msg).not_to include('#<Class')
    end

    it 'translates too few operands for a custom function (SI) with readable name' do
      calc = described_class.calculator
      error = begin
        calc.evaluate!('SI(1)')
              rescue Dentaku::ParseError => e
                e
      end
      msg = described_class.translate_error(error)
      expect(msg).to include("'SI'")
      expect(msg).not_to include('#<Class')
    end

    it 'formats arithmetic operators as their symbol' do
      expect(described_class.format_operator(Dentaku::AST::Addition)).to eq('+')
      expect(described_class.format_operator(Dentaku::AST::Multiplication)).to eq('*')
      expect(described_class.format_operator(Dentaku::AST::Division)).to eq('/')
      expect(described_class.format_operator(Dentaku::AST::Equal)).to eq('==')
    end

    it 'translates unbound variable in French' do
      error = begin
        described_class.calculator.evaluate!('x + 1')
              rescue Dentaku::UnboundVariableError => e
                e
      end
      expect(described_class.translate_error(error)).to eq("La variable 'x' n'est pas définie")
    end
  end

  describe '.detect_equals_operator_hint' do
    it 'detects single = and returns hint' do
      expect(described_class.detect_equals_operator_hint('SI({x} = 5, 1, 0)')).to include("Utilisez '=='")
    end

    it 'does not trigger on ==' do
      expect(described_class.detect_equals_operator_hint('SI({x} == 5, 1, 0)')).to be_nil
    end

    it 'does not trigger on >=' do
      expect(described_class.detect_equals_operator_hint('SI({x} >= 5, 1, 0)')).to be_nil
    end

    it 'does not trigger on <=' do
      expect(described_class.detect_equals_operator_hint('SI({x} <= 5, 1, 0)')).to be_nil
    end

    it 'does not trigger on !=' do
      expect(described_class.detect_equals_operator_hint('SI({x} != 5, 1, 0)')).to be_nil
    end

    it 'returns nil on blank expression' do
      expect(described_class.detect_equals_operator_hint('')).to be_nil
    end

    it 'does not trigger on = inside a double-quoted string' do
      expression = 'CONCATENER("https://www.mes-demarches.gov.pf/commencer/xxx?champ_Q2hhbXAtMTk3MDI3=", ENTIER({N° dossier}))'
      expect(described_class.detect_equals_operator_hint(expression)).to be_nil
    end

    it 'does not trigger on = inside a single-quoted string' do
      expect(described_class.detect_equals_operator_hint("CONCATENER('a=b', {x})")).to be_nil
    end

    it 'does not trigger on = inside a champ reference' do
      expect(described_class.detect_equals_operator_hint("SI({Montant = HT} > 5, {Nom de l'usager}, 0)")).to be_nil
    end

    it 'still detects single = outside strings' do
      expect(described_class.detect_equals_operator_hint('SI({x} = "a=b", 1, 0)')).to include("Utilisez '=='")
    end
  end

  # pf: Non-regression — les fonctions FR (SI, ARRONDI, SOMME, AGE…) sont des
  # noms d'API stables stockés en DB, pas des éléments d'UI. Elles doivent
  # être disponibles peu importe la locale d'affichage de l'utilisateur qui
  # consulte le dossier (sinon : un instructeur en UI anglaise voyait toutes
  # les formules retourner nil silencieusement).
  describe '.calculator (locale-agnostic)' do
    [:fr, :en].each do |locale|
      it "registers French functions even with I18n.locale=#{locale.inspect}" do
        I18n.with_locale(locale) do
          result = described_class.calculator.evaluate('ARRONDI(SI(x > 0, x * 1.16, 0))', x: 200)
          expect(result).to eq(232)
        end
      end
    end
  end
end
