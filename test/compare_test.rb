# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/library"

# compare between two files of rowshape verdicts, and the declared
# differences it reads.
class CompareTest < Minitest::Test
  Value = Rowshape::Verdicts::Value

  def setup
    Library.connect(Library.database("test"))
    ActiveRecord::Schema.define do
      create_table(:people, force: true) do |t|
        t.string :name
        t.string :team
      end
    end
  end

  # People whose name is one letter, unique in its team in any case.
  def people
    Class.new(ActiveRecord::Base) do
      self.table_name = "people"
      def self.model_name = ActiveModel::Name.new(self, nil, "Person")
      validates :name, length: {maximum: 1}
      validates :name, uniqueness: {scope: :team, case_sensitive: false}
    end
  end

  # The same rules on the same rows, read twice and written, give no
  # difference, whatever the rows and however the files write counts.
  def test_head_equal_to_base_gives_no_difference_for_any_rows
    Hegel.test(test_cases: 60) do |tc|
      rows = tc.draw(arrays(tuples(sampled_from(["a", "A", "ab", "", nil]), sampled_from([nil, "x"])), max_size: 12))
      counts = tc.draw(sampled_from(%i[banded hidden]))
      ActiveRecord::Base.with_connection { _1.execute("DELETE FROM people") }
      rows.each { |name, team| ActiveRecord::Base.with_connection { _1.insert(ActiveRecord::Base.sanitize_sql(["INSERT INTO people (name, team) VALUES (?, ?)", name, team])) } }
      base, head = 2.times.map { Rowshape::ShapeFile.parse(Rowshape.verdicts([people], counts:).to_json) }
      assert_equal [], Rowshape::Verdicts.compare(base, head)
    end
  end

  def file(counts: :banded, verdicts: {}, constraints: [])
    table = Rowshape::Table.new(name: "people", columns: [column("name", :string)])
    shapes = verdicts.to_h { |verdict, count| [shape(["rule", verdict]), count] }
    census = Rowshape::Census.new(table:, counts: shapes, constraints:)
    Rowshape::ShapeFile.new(tables: {"people" => census}, scan: Rowshape::Scan::VERDICTS.with(counts:))
  end

  def constraint(name, broken, reason = nil) = Rowshape::Constraint.new(name:, broken:, reason:)

  # A count differs only where no one count can be both values: 2 and 4
  # are both 1-4 in a banded file, and a hidden count can be any count
  # but 0.
  def test_a_count_is_compared_as_the_file_writes_it
    base = file(verdicts: {"ok" => 9, "name:too_long" => 2, "name:blank" => 6}, constraints: [constraint("people unique name", 3), constraint("people.name not null", 7)])
    head = file(verdicts: {"ok" => 4, "name:too_long" => 4, "name:taken" => 9}, constraints: [constraint("people unique name", nil, "expression"), constraint("people.name not null", 7)])
    assert_equal [
      "people error name:blank: 6 -> 0",
      "people error name:taken: 0 -> 9",
      "people unique name: 1-4 -> not counted (expression)"
    ], Rowshape::Verdicts.compare(base, head).map(&:line)
    hidden = file(counts: :hidden, verdicts: {"name:too_long" => 2, "name:blank" => 6, "name:taken" => 1}, constraints: [constraint("people unique name", nil, "expression")])
    assert_equal [
      "people error name:taken: 0 -> >0",
      "people unique name: 1-4 -> not counted (expression)",
      "people.name not null: 7 -> 0"
    ], Rowshape::Verdicts.compare(base, hidden).map(&:line)
    assert_equal ["people error name:blank: 0 -> >0", "people.name not null: 7 -> 0"], Rowshape::Verdicts.compare(head, hidden).map(&:line)
  end

  # A change that adds an error to rows that broke a rule already moves
  # them from one combination of errors to another. Their old error keeps
  # its count, so compare prints the one error the change added, and the
  # combinations only when asked. An error's value adds up the verdicts
  # that hold it, as the file writes them: 1-4 and 7 are 8 to 11.
  def test_rows_that_gain_an_error_are_one_line_of_the_error
    base = file(verdicts: {"ok" => 30, "name:too_long" => 7})
    head = file(verdicts: {"ok" => 28, "name:taken" => 2, "name:taken,name:too_long" => 7})
    assert_equal ["people error name:taken: 0 -> 8-11"], Rowshape::Verdicts.compare(base, head).map(&:line)
    assert_equal [
      "people error name:taken: 0 -> 8-11",
      "people rule name:taken: 0 -> 1-4",
      "people rule name:taken,name:too_long: 0 -> 7",
      "people rule name:too_long: 7 -> 0"
    ], Rowshape::Verdicts.compare(base, head, combinations: true).map(&:line)
    hidden = file(counts: :hidden, verdicts: {"ok" => 28, "name:taken" => 2, "name:taken,name:too_long" => 7})
    assert_equal ["people error name:taken: 0 -> >1"], Rowshape::Verdicts.compare(base, hidden).map(&:line)
  end

  # Over any rows on each side, banded or hidden, the rows of an error
  # are inside the value compare gives it, so an error whose rows a change
  # leaves as they were is never a line.
  def test_the_rows_of_an_error_are_inside_its_value_on_each_side
    Hegel.test(test_cases: 100) do |tc|
      errors = %w[name:blank name:taken name:too_long]
      verdicts = [["ok"]] + errors.combination(1).to_a + errors.combination(2).to_a
      sides = 2.times.map { tc.draw(arrays(sampled_from(verdicts), max_size: 30)).map { _1.join(",") } }
      files = sides.map { |rows| Rowshape::ShapeFile.parse(file(counts: tc.draw(sampled_from(%i[banded hidden])), verdicts: rows.tally).to_json) }
      values = files.map { Rowshape::Verdicts.values(_1) }
      targets = Rowshape::Verdicts.compare(*files).map(&:target)
      errors.each do |error|
        target = "people error #{error}"
        rows = sides.map { |side| side.count { _1.split(",").include?(error) } }
        rows.zip(values).each do |count, held|
          _, value = held.fetch(target, [Rowshape::Verdicts::ROW_INVALID, Value::ZERO])
          assert value.meets?(Value.new(min: count, max: count, reason: nil)), "#{target}: #{count} rows, and the value is #{value}"
        end
        refute_includes targets, target if rows.uniq.size == 1
      end
    end
  end

  def test_a_declared_value_meets_a_value_when_some_count_is_both
    banded, hidden, seven = Value.new(min: 1, max: 4, reason: nil), Value.new(min: 1, max: nil, reason: nil), Value.new(min: 7, max: 7, reason: nil)
    parse = ->(text) { Rowshape::Verdicts::Declared.value(text, "d.md", 1) }
    assert banded.meets?(parse.("2"))
    refute banded.meets?(parse.("5"))
    assert hidden.meets?(parse.("40"))
    assert seven.meets?(parse.("5-10"))
    assert seven.meets?(parse.(">6"))
    refute seven.meets?(parse.(">7"))
    refute Value::ZERO.meets?(parse.(">0"))
    assert Value.new(min: 0, max: 0, reason: "type").meets?(parse.("any"))
    refute Value.new(min: 0, max: 0, reason: "type").meets?(parse.("0"))
  end

  def test_a_declared_table_is_read_from_its_header_to_its_last_row
    text = <<~MARKDOWN
      Some prose first.

      | Target | Observation | Before | After |
      |--------|-------------|--------|-------|
      | `people unique name` | x_constraint_broken | 0 | any |
      | page load | x_latency | 1 | 2 |

      | Target | Observation | Before | After |
      | --- | --- | --- | --- |
      | people.name not null | x_constraint_broken | 0 | 1 |
    MARKDOWN
    declared = Rowshape::Verdicts::Declared.parse(text, "d.md")
    assert_equal [[5, "people unique name", "x_constraint_broken"]], declared.rows.map { _1.first(3) }
    error = assert_raises(Rowshape::Error) { Rowshape::Verdicts::Declared.parse("| Target | Before |\n", "d.md") }
    assert_equal "d.md: no table with the header | Target | Observation | Before | After |", error.message
    error = assert_raises(Rowshape::Error) { Rowshape::Verdicts::Declared.parse(text.sub("| page load | x_latency | 1 | 2 |", "| people unique name | x_constraint_broken | 0 | 0 |"), "d.md") }
    assert_equal "d.md:6: people unique name is declared on line 5 too", error.message
    error = assert_raises(Rowshape::Error) { Rowshape::Verdicts::Declared.parse(text.sub("| page load | x_latency | 1 | 2 |", "| page load | 2 |"), "d.md") }
    assert_equal "d.md:6: a row of 4 cells, not 2", error.message
  end

  def test_files_that_are_no_verdicts_or_sample_a_table_unlike_are_refused
    table = Rowshape::Table.new(name: "people", columns: [column("name", :string)])
    scan = Rowshape::ShapeFile.new(tables: {"people" => Rowshape::Census.new(table:, counts: {})})
    error = assert_raises(Rowshape::Error) { Rowshape::Verdicts.compare(file, scan, head_path: "scan.json") }
    assert_equal "scan.json is no file of rowshape verdicts: its scan read the columns", error.message
    sampled = Rowshape::ShapeFile.new(tables: {"people" => Rowshape::Census.new(table:, counts: {}, sample: 10)}, scan: Rowshape::Scan::VERDICTS)
    error = assert_raises(Rowshape::Error) { Rowshape::Verdicts.compare(file, sampled) }
    assert_equal "people sample differs: none in BASE, 1/10 in HEAD", error.message
  end
end
