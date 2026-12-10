# frozen_string_literal: true

require "test_helper"
require "rowshape/hegel"

class HegelTest < Minitest::Test
  TABLE = Rowshape::Table.new(name: "branches", columns: [
    Rowshape::Column.new(name: "name", kind: :string, min: nil, max: nil, max_length: 60, listed: nil, keys: false),
    Rowshape::Column.new(name: "status", kind: :string, min: nil, max: nil, max_length: nil, listed: %w[open closed], keys: false),
    Rowshape::Column.new(name: "desks", kind: :integer, min: 1, max: 20, max_length: nil, listed: nil, keys: false)
  ])

  CENSUS = Rowshape::Census.new(table: TABLE, counts: {
    Rowshape::Shape.new(features: [["name", "len 2+ [ascii digit space]"], %w[status =open], %w[desks in], %w[rule ok]].map { Rowshape::Feature.new(column: _1, klass: _2) }) => 80,
    Rowshape::Shape.new(features: [["name", "len 2+ [ja] pad"], %w[status =closed], %w[desks max], %w[rule ok]].map { Rowshape::Feature.new(column: _1, klass: _2) }) => 9,
    Rowshape::Shape.new(features: [["name", "len >60 [ja]"], ["status", "not listed"], ["desks", "<min"], ["rule", "desks:greater_than_or_equal_to"]].map { Rowshape::Feature.new(column: _1, klass: _2) }) => 1
  })

  def test_every_drawn_row_falls_back_into_one_of_the_shapes
    columns = Rowshape::Features::Columns.new(TABLE)
    wanted = CENSUS.cover.map { |shape| shape.features.reject { _1.column == "rule" } }
    Hegel.test(test_cases: 300) do |tc|
      row = tc.draw(Rowshape::Hegel.rows(CENSUS))
      assert_includes wanted, columns.of(row)
    end
  end

  def test_a_failure_shrinks_to_the_simplest_shape_that_fails_and_its_least_values
    output = StringIO.new
    error = assert_raises(RuntimeError) do
      Hegel.test(test_cases: 300, output:, seed: 1, derandomize: true) do |tc|
        row = tc.draw(Rowshape::Hegel.rows(CENSUS))
        raise "desks #{row["desks"]}" if row["desks"] < 1 || row["desks"] > 19
      end
    end
    assert_equal "desks 20", error.message
    assert_includes output.string, "row = #{{"name" => "あ ", "status" => "closed", "desks" => 20}.inspect}"
  end

  # Ten shapes today's rules let in and one they refuse, as in a table whose
  # old rows are few. Seeded, so the counts are the same on every run: the
  # old draw, one position per shape and every band value alike, gave 28
  # refused rows and 4 at the edge of the band in 200.
  def test_a_refused_shape_and_the_edge_of_its_band_are_drawn_often
    names = %w[ascii digit ja other].flat_map { |a| %w[ascii digit ja other].map { |b| "len 2+ [#{[a, b].uniq.sort.join(" ")}]" } }.uniq
    counts = names.to_h { |name| [Rowshape::Shape.new(features: [["name", name], %w[status =open], %w[desks in], %w[rule ok]].map { Rowshape::Feature.new(column: _1, klass: _2) }), 50] }
    refused = Rowshape::Shape.new(features: [["name", "len 1 [ascii]"], %w[status =open], ["desks", "<min"], ["rule", "desks:greater_than_or_equal_to"]].map { Rowshape::Feature.new(column: _1, klass: _2) })
    census = Rowshape::Census.new(table: TABLE, counts: counts.merge(refused => 1))
    drawn = []
    Hegel.test(test_cases: 200, seed: 7, derandomize: true) { |tc| drawn << tc.draw(Rowshape::Hegel.rows(census, shapes: census.counts.keys))["desks"] }
    assert_operator drawn.count { _1 < 1 }, :>=, 40
    assert_operator drawn.count(0), :>=, 8
  end

  MEMBERS = Rowshape::Table.new(name: "members", columns: [TABLE.column("name")], children: %w[loans])

  # Each count class with a name of its own, so a row tells its shape.
  NAMES = {"0" => "len 1 [ascii]", "1" => "len 1 [digit]", "2+" => "len 1 [ja]"}.freeze

  def members_census(rows) = Rowshape::Census.new(table: MEMBERS, counts: rows.to_h { |klass, count| [shape(["name", NAMES.fetch(klass)], ["loans count", klass], %w[rule ok]), count] })

  def test_a_drawn_row_says_how_many_children_to_make_within_their_class
    census = members_census("0" => 40, "1" => 9, "2+" => 3)
    columns = Rowshape::Features::Columns.new(MEMBERS)
    drawn = []
    Hegel.test(test_cases: 300, seed: 1, derandomize: true) do |tc|
      row = tc.draw(Rowshape::Hegel.rows(census, shapes: census.counts.keys))
      assert_kind_of Hash, row
      klass = NAMES.key(columns.of(row).fetch(0).klass)
      assert_equal({"loans" => klass}, row.children.transform_values { Rowshape::Count.classify(_1) })
      assert_operator row.children.fetch("loans"), :<=, 2 + Rowshape::Count::SPAN
      drawn << row.children.fetch("loans")
    end
    assert_equal [0, 1, 2, 3, 4, 5], drawn.uniq.sort
  end

  def test_a_failure_on_the_children_shrinks_to_the_fewest_and_names_them
    output = StringIO.new
    census = members_census("0" => 40, "2+" => 3)
    error = assert_raises(RuntimeError) do
      Hegel.test(test_cases: 300, output:, seed: 1, derandomize: true) do |tc|
        row = tc.draw(Rowshape::Hegel.rows(census, shapes: census.counts.keys))
        raise "#{row.children.fetch("loans")} loans" if row.children.fetch("loans") > 1
      end
    end
    assert_equal "2 loans", error.message
    assert_includes output.string, "row = #{{"name" => "あ"}.inspect} children=#{{"loans" => 2}.inspect}"
  end

  def test_a_census_with_no_shapes_has_nothing_to_draw
    error = assert_raises(Rowshape::Error) { Rowshape::Hegel.rows(Rowshape::Census.empty(TABLE)) }
    assert_equal "branches has no shapes to draw from", error.message
  end
end
