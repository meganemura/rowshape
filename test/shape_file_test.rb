# frozen_string_literal: true

require "test_helper"

class ShapeFileTest < Minitest::Test
  def floored(file)
    file.with(tables: file.tables.transform_values { |census| census.with(counts: census.counts.transform_values { _1 < Rowshape::ShapeFile::FLOOR ? 1 : _1 }) })
  end

  def test_writing_and_reading_a_file_loses_nothing_but_the_small_counts
    Hegel.test(test_cases: 200) do |tc|
      tables = tc.draw(arrays(text(min_size: 1, max_size: 6), max_size: 3)).uniq.to_h do |name|
        columns = tc.draw(integers(min_value: 0, max_value: 3)).times.map { Draw.column(tc, "c#{_1}") }
        klasses = text(max_size: 8)
        counts = tc.draw(arrays(tuples(arrays(klasses, min_size: columns.size, max_size: columns.size), integers(min_value: 1, max_value: 100)), max_size: 6))
          .to_h { |row, count| [Rowshape::Shape.new(features: columns.zip(row).map { |column, klass| feature(column.name, klass) }), count] }
        [name, Rowshape::Census.new(table: Rowshape::Table.new(name:, columns:, children: tc.draw(arrays(text(min_size: 1, max_size: 6), max_size: 2)).uniq), counts:)]
      end
      file = Rowshape::ShapeFile.new(tables:)
      assert_equal floored(file), Rowshape::ShapeFile.parse(file.to_json)
    end
  end

  def test_the_layout_puts_one_column_or_shape_on_a_line
    table = Rowshape::Table.new(name: "loans", columns: [column("renewals", :integer, min: 0, max: 3), column("title", :string, max_length: 40)])
    census = Rowshape::Census.new(table:, counts: {shape(%w[renewals in], ["title", "len 2+ [ascii]"]) => 12, shape(%w[renewals <min], ["title", "len 1 [ja]"]) => 2})
    assert_equal <<~JSON, Rowshape::ShapeFile.new(tables: {"loans" => census}).to_json
      {
        "version": 3,
        "tables": {
          "loans": {
            "columns": [
              {"name":"renewals","kind":"integer","min":0,"max":3,"max_length":null,"listed":null,"keys":false},
              {"name":"title","kind":"string","min":null,"max":null,"max_length":40,"listed":null,"keys":false}
            ],
            "children": [],
            "shapes": [
              {"count":1,"features":[["renewals","<min"],["title","len 1 [ja]"]]},
              {"count":12,"features":[["renewals","in"],["title","len 2+ [ascii]"]]}
            ]
          }
        }
      }
    JSON
  end

  def test_a_file_of_another_kind_is_refused
    assert_equal "not a rowshape file: version 2, expected 3", assert_raises(Rowshape::Error) { Rowshape::ShapeFile.parse(%q({"version":2})) }.message
    assert_equal "column a has an unknown kind money", assert_raises(Rowshape::Error) {
      Rowshape::ShapeFile.parse(%q({"version":3,"tables":{"t":{"columns":[{"name":"a","kind":"money","min":null,"max":null,"max_length":null,"listed":null}],"shapes":[]}}}))
    }.message
  end
end
