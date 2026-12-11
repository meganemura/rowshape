# frozen_string_literal: true

require "test_helper"
require "active_record"
require "open3"
require "tmpdir"
require_relative "fixtures/library/catalog"

# A shelf of several classes, whose tall ones must each have a label no
# other tall one has, by a validator only the subclass declares.
class Shelf < ActiveRecord::Base
end

class TallShelf < Shelf
  validates :label, uniqueness: true
end

# The counts of rowshape verdicts: SQL counts the rows a uniqueness
# validator finds taken, as Rails' own query does row by row, and the rows
# that break each constraint a schema declares and the copy lacks.
class VerdictsTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    ActiveRecord::Schema.define do
      create_table(:people, force: true) do |t|
        t.string :name
        t.string :team
        t.boolean :active
      end
      create_table(:shelves, force: true) do |t|
        t.string :type
        t.string :label
      end
    end
  end

  # A model of people with one uniqueness validator of +options+. It has
  # no name, so no scan of every model reads it, and a model name for the
  # messages of its errors.
  def people(options)
    model = Class.new(ActiveRecord::Base) do
      self.table_name = "people"
      def self.model_name = ActiveModel::Name.new(self, nil, "Person")
    end
    model.validates :name, uniqueness: options
    model
  end

  def planned(model, part: Rowshape::Part::WHOLE) = Rowshape::Source::ActiveRecord.constraints(model, part:)

  def counted(model, **) = planned(model, **).map(&:call)

  # The rows of +model+ whose key is in from...to that Rails' validator,
  # querying the table for each, finds taken.
  def taken(model, from, to)
    rows = model.order(:id).to_a.select { (from.nil? || _1.id >= from) && (to.nil? || _1.id < to) }
    rows.count { !_1.valid? && _1.errors.of_kind?(:name, :taken) }
  end

  def test_the_count_of_a_uniqueness_validator_is_the_rows_its_query_finds_taken
    Hegel.test(test_cases: 150) do |tc|
      rows = tc.draw(arrays(tuples(sampled_from(["a", "A", "b", "a ", nil]), sampled_from([nil, "x", "y"]), sampled_from([true, false, nil])), max_size: 10))
      options = {}
      options[:case_sensitive] = tc.draw(booleans) if tc.draw(booleans)
      options[:scope] = :team if tc.draw(booleans)
      options[:conditions] = -> { where(active: true) } if tc.draw(booleans)
      options[:allow_nil] = true if tc.draw(booleans)
      from, to = tc.draw(optional(integers(min_value: 1, max_value: 6))), tc.draw(optional(integers(min_value: 1, max_value: 11)))
      ActiveRecord::Base.with_connection { _1.execute("DELETE FROM people") }
      ids = rows.map { |name, team, active| ActiveRecord::Base.with_connection { _1.insert(Arel.sql(ActiveRecord::Base.sanitize_sql(["INSERT INTO people (name, team, active) VALUES (?, ?, ?)", name, team, active]))) } }
      model = people(options)
      offset = ids.min.to_i - 1
      part = Rowshape::Part.new(from: from&.+(offset), to: to&.+(offset), sample: nil)
      constraint = counted(model, part:).fetch(0)
      assert_equal taken(model, part.from, part.to), constraint.broken, "#{rows} #{options} #{from}...#{to}"
    end
  end

  def test_a_uniqueness_validator_sql_cannot_follow_is_named_with_its_reason
    model = Class.new(ActiveRecord::Base) do
      self.table_name = "people"
      def self.model_name = ActiveModel::Name.new(self, nil, "Person")
      belongs_to :leader, class_name: "Member", optional: true
      normalizes :team, with: -> { _1.strip }
      validates :name, uniqueness: {if: -> { active }}
      validates :name, uniqueness: {unless: -> { active }}
      validates :name, uniqueness: {conditions: ->(person) { where(team: person.team) }}
      validates :name, uniqueness: {allow_blank: true}
      validates :name, uniqueness: {scope: :leader}
      validates :name, uniqueness: {scope: :team}
      validates :name, uniqueness: {scope: :nickname}
      validates :name, uniqueness: {on: :create}
      validates :name, uniqueness: {on: :update, scope: :active}
    end
    assert_equal [
      ["people uniqueness name", nil, "if"],
      ["people uniqueness name 2", nil, "unless"],
      ["people uniqueness name 3", nil, "conditions"],
      ["people uniqueness name 4", nil, "allow_blank"],
      ["people uniqueness name scope leader", nil, "association"],
      ["people uniqueness name scope team", nil, "type"],
      ["people uniqueness name scope nickname", nil, "no column"],
      ["people uniqueness name scope active", 0, nil]
    ], counted(model).map { [_1.name, _1.broken, _1.reason] }
  end

  # A validator of a subclass runs on its rows alone, and compares them
  # with the rows of its own class; a row of a class the code no longer
  # has is never validated.
  def test_a_subclass_validator_counts_the_rows_of_its_class
    ActiveRecord::Base.with_connection do |connection|
      connection.execute("INSERT INTO shelves (type, label) VALUES ('TallShelf', 'a'), ('TallShelf', 'a'), ('TallShelf', 'b'), (NULL, 'a'), ('Shelf', 'b'), ('Gone', 'a')")
    end
    assert_equal [["shelves uniqueness label of TallShelf", 2, nil]], counted(Shelf).map { [_1.name, _1.broken, _1.reason] }
    assert_equal 2, TallShelf.all.count { !_1.valid? }
  end

  # The library's copy against the schema of the stricter rules: each
  # constraint the copy lacks, with the rows of the copy that break it.
  def test_each_constraint_the_schema_declares_and_the_copy_lacks_counts_the_rows_that_break_it
    Dir.mktmpdir("rowshape") do |dir|
      schema = stricter_schema(dir)
      Library.connect(Library.database("test", dir:))
      Catalog.create_schema
      Library.today!
      Catalog.today!
      Library.legacy!
      Catalog.legacy!
      file = Rowshape.verdicts([Member, Loan, Hold], schema: Library.config(schema))
      assert_equal({
        "holds" => [["holds unique member_id", 2, nil]],
        "loans" => [["loans check renewals_in_range", 1, nil], ["loans foreign key member_id", 1, nil]],
        "members" => [["members unique name", 0, nil], ["members.preferences not null", 2, nil]]
      }, file.tables.transform_values { |census| census.constraints.map { [_1.name, _1.broken, _1.reason] } })
      # With a part, each counts the rows of the part.
      part = Rowshape.verdicts([Member], schema: Library.config(schema), from: 4)
      assert_equal [["members unique name", 0, nil], ["members.preferences not null", 1, nil]], part.table("members").constraints.map { [_1.name, _1.broken, _1.reason] }
      # A unique index counts the rows of the part among every row of the
      # table: member 1 holds two items, and the part that holds member 1
      # counts both.
      held = [nil, 2].zip([2, nil]).map do |from, to|
        Rowshape.verdicts([Hold], schema: Library.config(schema), from:, to:).table("holds").constraints.map { [_1.name, _1.broken] }
      end
      assert_equal [[["holds unique member_id", 2]], [["holds unique member_id", 0]]], held
      # A part of each rows file: a key of each row whose verdict is not ok.
      rows = File.join(dir, "prod.json.rows")
      writer = Rowshape::Verdicts::RowsFile.new(rows)
      Rowshape.verdicts([Loan], rows: writer)
      writer.close
      assert_equal [%({"table":"loans","id":2,"verdict":"renewals:greater_than_or_equal_to"})], File.readlines(rows, chomp: true)
    end
  end

  # What stops a scan in these tests, as a kill or a lost connection would.
  class Stop < StandardError; end

  # A scan of verdicts stopped after any batch, any number of times, and
  # run again on its place with its rows file cut to the place, writes the
  # file and the rows of one scan that never stopped, and counts each
  # constraint of a table once, after its last row.
  def test_verdicts_stopped_anywhere_go_on_to_the_file_and_the_rows_of_one_scan
    Catalog.create_schema
    Library.today!
    Catalog.today!
    Library.legacy!
    Catalog.legacy!
    ActiveRecord::Base.with_connection { _1.execute("INSERT INTO shelves (type, label) VALUES ('TallShelf', 'a'), ('TallShelf', 'a'), ('Gone', 'a')") }
    models = [Member, Loan, Hold, Shelf]
    Dir.mktmpdir("rowshape") do |dir|
      rows = File.join(dir, "prod.json.rows")
      writer = Rowshape::Verdicts::RowsFile.new(rows)
      whole = Rowshape.verdicts(models, batch: 2, rows: writer)
      writer.close
      expected = File.read(rows)
      Hegel.test(test_cases: 30) do |tc|
        stops = tc.draw(arrays(integers(min_value: 1, max_value: 20), max_size: 3))
        path = File.join(dir, "prod.json.checkpoint")
        FileUtils.rm_rf(path)
        FileUtils.rm_f(rows)
        counted = 0
        loop do
          stop = stops.shift
          calls = 0
          progress = ->(_, _) { raise Stop if stop && (calls += 1) == stop }
          checkpoint = Rowshape::Checkpoint.new(path, every: 0.0)
          writer = Rowshape::Verdicts::RowsFile.new(rows, from: checkpoint.written)
          subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| counted += 1 if payload[:name] == "Rowshape constraint" }
          file = begin
            Rowshape.verdicts(models, batch: 2, rows: writer, progress:, checkpoint:)
          rescue Stop
            next
          ensure
            ActiveSupport::Notifications.unsubscribe(subscriber)
            writer.close
          end
          assert_equal whole.to_json, file.to_json
          assert_equal expected, File.read(rows)
          assert_equal 1, counted
          break
        end
      end
    end
  end

  # A table whose read stopped on an error the scan goes on from is
  # unread: the keys of its rows are taken back, and so is its place.
  def test_a_table_left_unread_leaves_no_key_and_no_place
    Library.today!
    Library.legacy!
    Dir.mktmpdir("rowshape") do |dir|
      rows = File.join(dir, "prod.json.rows")
      checkpoint = Rowshape::Checkpoint.new(File.join(dir, "prod.json.checkpoint"), every: 0.0)
      writer = Rowshape::Verdicts::RowsFile.new(rows)
      progress = ->(table, read) { raise Stop, "stopped" if table == "members" && read > 2 }
      file = Rowshape.verdicts([Loan, Member], rows: writer, batch: 2, progress:, checkpoint:, failed: ->(_, _) {})
      writer.close
      assert_equal({"members" => "VerdictsTest::Stop"}, file.unread)
      assert_equal [%({"table":"loans","id":2,"verdict":"renewals:greater_than_or_equal_to"})], File.readlines(rows, chomp: true)
      assert_equal ["loans.json"], Dir.children(checkpoint.path)
    end
  end

  def test_a_schema_that_cannot_be_compared_is_refused
    Dir.mktmpdir("rowshape") do |dir|
      missing = File.join(dir, "missing.sqlite3")
      if Library::DATABASE == "sqlite"
        error = assert_raises(Rowshape::Error) { Rowshape.verdicts([Member], schema: {adapter: "sqlite3", database: missing}) }
        assert_equal "no database #{missing} to read the schema from", error.message
        refute File.exist?(missing)
      end
      empty = Library.database("empty", dir:)
      Library.connect(empty)
      ActiveRecord::Base.with_connection { |connection| connection.data_sources.each { connection.drop_table(_1) } }
      Library.connect(Library.database("test", dir:))
      error = assert_raises(Rowshape::Error) { Rowshape.verdicts([Member], schema: Library.config(empty)) }
      assert_equal "the schema's database #{empty} holds no table", error.message
      error = assert_raises(Rowshape::Error) { Rowshape.verdicts([Member], schema: "staging") }
      assert_equal "no database primary in the staging environment of the app's database configuration; name another environment or a URL", error.message
    end
  end

  # The stricter rules' schema, made in a process of its own: stricter.rb
  # replaces the library's models.
  def stricter_schema(dir)
    database = Library.database("schema", dir:)
    script = 'require "active_record"; require "./catalog"; require "./stricter"; Library.stricter_schema!(ARGV.fetch(0))'
    _, err, status = Open3.capture3(RbConfig.ruby, "-e", script, database, chdir: File.expand_path("fixtures/library", __dir__))
    assert status.success?, err
    database
  end
end
