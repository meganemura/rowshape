# frozen_string_literal: true

require "test_helper"

class ShapeFileTest < Minitest::Test
  # The file of a scan of drawn rows is read back whole: test/grammar_test.rb.

  def test_the_layout_puts_one_column_parent_or_shape_on_a_line
    member = Rowshape::Parent.new(name: "member", foreign_key: "member_id", foreign_type: nil, columns: [column("status", :string, listed: %w[active closed])])
    table = Rowshape::Table.new(name: "loans", columns: [column("renewals", :integer, min: 0, max: 3), column("title", :string, max_length: 40)], parents: [member])
    constraints = [Rowshape::Constraint.new(name: "loans check renewals_in_range", broken: 3, reason: nil), Rowshape::Constraint.new(name: "loans uniqueness title", broken: nil, reason: "if")]
    census = Rowshape::Census.new(table:, counts: {shape(%w[renewals in], ["title", "len 2+ [ascii]"]) => 12, shape(%w[renewals <min], ["title", "len 1 [ja]"]) => 2}, sample: 10, constraints:)
    assert_equal <<~JSON, Rowshape::ShapeFile.new(tables: {"loans" => census}, unread: {"holds" => "ActiveRecord::StatementInvalid"}).to_json
      {
        "version": 8,
        "scan": {"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"},
        "tables": {
          "holds": {
            "error": "ActiveRecord::StatementInvalid"
          },
          "loans": {
            "sample": 10,
            "columns": [
              {"name":"renewals","kind":"integer","min":0,"max":3,"max_length":null,"listed":null,"keys":false},
              {"name":"title","kind":"string","min":null,"max":null,"max_length":40,"listed":null,"keys":false}
            ],
            "children": [],
            "parents": [
              {"name":"member","foreign_key":"member_id","foreign_type":null,"columns":[{"name":"status","kind":"string","min":null,"max":null,"max_length":null,"listed":["active","closed"],"keys":false}]}
            ],
            "constraints": [
              {"constraint":"loans check renewals_in_range","broken":1},
              {"constraint":"loans uniqueness title","not_counted":"if"}
            ],
            "shapes": [
              {"count":1,"features":[["renewals","<min"],["title","len 1 [ja]"]]},
              {"count":12,"features":[["renewals","in"],["title","len 2+ [ascii]"]]}
            ]
          }
        }
      }
    JSON
  end

  def test_a_sample_is_written_only_for_the_table_read_as_a_sample
    whole = Rowshape::Census.empty(Rowshape::Table.new(name: "members", columns: []))
    part = Rowshape::Census.empty(Rowshape::Table.new(name: "loans", columns: [])).with(sample: 2)
    file = Rowshape::ShapeFile.new(tables: {"loans" => part, "members" => whole})
    tables = JSON.parse(file.to_json).fetch("tables")
    assert_equal 2, tables.fetch("loans").fetch("sample")
    refute tables.fetch("members").key?("sample")
    assert_equal file.to_json, Rowshape::ShapeFile.parse(file.to_json).to_json
  end

  def test_a_file_of_another_kind_is_refused
    assert_equal "not a rowshape file: version 6, expected 8", assert_raises(Rowshape::Error) { Rowshape::ShapeFile.parse(%q({"version":6})) }.message
    assert_equal 'not a rowshape file: table t column a has an unknown kind "money"', assert_raises(Rowshape::Error) {
      Rowshape::ShapeFile.parse(%q({"version":8,"scan":{"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"},"tables":{"t":{"columns":[{"name":"a","kind":"money","min":null,"max":null,"max_length":null,"listed":null,"keys":false}],"children":[],"parents":[],"constraints":[],"shapes":[]}}}))
    }.message
    assert_equal "not a rowshape file: table t column a has no keys", assert_raises(Rowshape::Error) {
      Rowshape::ShapeFile.parse(%q({"version":8,"scan":{"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"},"tables":{"t":{"columns":[{"name":"a","kind":"string","min":null,"max":null,"max_length":null,"listed":null}],"children":[],"parents":[],"constraints":[],"shapes":[]}}}))
    }.message
  end
end
