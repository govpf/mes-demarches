# frozen_string_literal: true

# pf: spec de caractérisation du typage et de la mise en forme des valeurs de formule.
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

  describe '.typed_row_value' do
    def row_value(type_champ, value, output_type: nil)
      champ = double('champ', value:)
      tdc = double('tdc', type_champ:, formule_output_type: output_type)
      described_class.typed_row_value(champ, tdc)
    end

    it 'convertit selon le type_champ du sous-champ' do
      expect(row_value('integer_number', '5')).to eq(5)
      expect(row_value('decimal_number', '5')).to eq(5.0)
      expect(row_value('yes_no', 'true')).to be(true)
      expect(row_value('yes_no', 'false')).to be(false)
      expect(row_value('yes_no', '')).to be_nil
      expect(row_value('checkbox', 'true')).to be(true)
      expect(row_value('checkbox', 'on')).to be(true)
      expect(row_value('checkbox', 'false')).to be(false)
      expect(row_value('checkbox', '')).to be(false)
      expect(described_class.typed_row_value(nil, double('tdc', type_champ: 'checkbox'))).to be(false)
      expect(described_class.typed_row_value(nil, double('tdc', type_champ: 'yes_no'))).to be_nil
      expect(row_value('date', '2026-01-15')).to eq(Date.new(2026, 1, 15))
      expect(row_value('text', 'abc')).to eq('abc')
      expect(row_value('text', '')).to be_nil
      expect(row_value('formule', '1000', output_type: 'number')).to eq(1000)
    end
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
