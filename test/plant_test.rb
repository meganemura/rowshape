# frozen_string_literal: true

require "test_helper"
require "active_record"
require "active_support/string_inquirer"
require "rowshape/hegel"
require_relative "fixtures/library/library"

# Rowshape.plant on the library app's models, in a real SQLite database.
class PlantTest < Minitest::Test
  # A date, a time of day, and a check, which the library's tables lack.
  class Notice < ActiveRecord::Base
    validates :copies, numericality: {greater_than: 0}
  end

  def setup
    Library.connect(Library.database("test"))
    ActiveRecord::Schema.define do
      create_table :notices, force: true do |t|
        t.date :due_on
        t.time :opens_at
        t.integer :copies, null: false
        t.check_constraint "copies <> 13", name: "no_thirteen"
      end
    end
  end

  def stored(model, id) = model.connection.select_one("SELECT * FROM #{model.table_name} WHERE id = #{id}")

  # Every shape of the copy, drawn by Rowshape::Hegel.rows with its values
  # and its parent inside each class, planted after its parent and read
  # back, has the same shape: the class of each column, the order of each
  # pair of times, what its parent is, and what today's rules say.
  def test_a_row_planted_after_its_parent_reads_back_as_the_shape_it_was_drawn_from
    Library.today!
    Library.legacy!
    file = Rowshape.scan([Member, Loan], children: false, parent_columns: ["loans.member.deleted_at"])
    member = file.table("members").smallest_rows.values.first
    {Member => "members", Loan => "loans"}.each do |model, name|
      census = file.table(name)
      features = Rowshape.features(census.table, lookup: Rowshape::Source::ActiveRecord.lookup(model, census.table.parents))
      Hegel.test(test_cases: 100) do |tc|
        shape = tc.draw(sampled_from(census.counts.keys))
        row = tc.draw(Rowshape::Hegel.rows(census, shapes: [shape]))
        model.transaction do
          keys = row.parents.to_h { |association, parent| ["#{association}_id", member_id(member, parent)] }
          record = Rowshape.plant(model, row.merge(keys))
          assert_equal shape, Rowshape::Shape.new(features: features.call([record]).first), row.inspect
          raise ActiveRecord::Rollback
        end
      end
    end
  end

  # The key of the member a drawn row needs, as the skill plants one: the
  # smallest member with the parent's state columns put in, planted first,
  # or a key no member has.
  def member_id(member, parent)
    case parent
    when Hash then Rowshape.plant(Member, member.merge(parent)).id
    when Rowshape::Parent::MISSING then Member.unscoped.maximum(:id).to_i + 1
    end
  end

  # The padded name that normalizes would strip, the plan the enum does not
  # list, and the JSON text null, which the model would write as no value
  # at all, all go in as given.
  def test_a_planted_row_keeps_what_the_model_would_rewrite_and_skips_its_callbacks
    Member.after_create { raise "a callback ran" }
    member = Rowshape.plant(Member, {"name" => " a ", "plan" => "gold", "fines_cents" => 0, "preferences" => "null", "created_at" => "2000-01-01T00:00:00Z", "updated_at" => "2000-01-02T00:00:01Z"})
    assert_equal [Member, " a "], [member.class, member.name]
    assert_equal({"name" => " a ", "plan" => "gold", "preferences" => "null"}, stored(Member, member.id).slice("name", "plan", "preferences"))
    assert_equal Time.utc(2000, 1, 2, 0, 0, 1), member.updated_at
  ensure
    Member.reset_callbacks(:create)
  end

  # A row from gaps or rows holds its times as ISO 8601 text, and one from
  # a census as Time. Either is written the way ActiveRecord writes the
  # column's type, so a query compares it with the rows the test made: a
  # date column takes the day alone, and a time column the time of day.
  def test_a_time_is_written_as_the_column_writes_it
    notice = Rowshape.plant(Notice, {"due_on" => Time.utc(2000, 1, 2, 3), "opens_at" => "2000-01-01T10:00:01Z", "copies" => 0})
    assert_equal [notice], Notice.where(due_on: Date.new(2000, 1, 2), opens_at: Time.utc(2000, 1, 1, 10, 0, 1)).to_a
  end

  # A row of each model that every database holds, which an entry of
  # Library::SOME_DATABASES changes in one column.
  HELD = {
    "Member" => {"name" => "a", "plan" => "basic", "fines_cents" => 0, "preferences" => nil, "created_at" => Time.utc(2000), "updated_at" => Time.utc(2000)},
    "Loan" => {"member_id" => 1, "title" => "a", "renewals" => 0, "lost" => false, "borrowed_at" => Time.utc(2000), "returned_at" => nil, "created_at" => Time.utc(2000), "updated_at" => Time.utc(2000)}
  }.freeze

  # Where the database holds the row, a scan and the results of each row
  # read its column as the entry's class. Everywhere else the database
  # refuses it with its own error, which ActiveRecord raises, and not one
  # of rowshape's.
  def test_a_row_only_some_databases_hold_is_held_or_refused_by_the_database
    Library::SOME_DATABASES.each do |name, entry|
      model = Object.const_get(entry.fetch(:model))
      column = entry.fetch(:column)
      row = HELD.fetch(entry.fetch(:model)).merge(column => entry.fetch(:value))
      model.transaction do
        if entry.fetch(:on).include?(Library::DATABASE)
          Rowshape.plant(model, row)
          census = Rowshape.scan([model], rule: false, children: false, parents: false).table(model.table_name)
          assert_equal [entry.fetch(:klass)], census.counts.keys.map { _1.to_h.fetch(column) }, name
          results = []
          Rowshape::Source::ActiveRecord.each_result(model, Rowshape.features(census.table, rule: false)) { |result| results << result[:key].find { _1.column == column }.klass }
          assert_equal [entry.fetch(:klass)], results, name
        else
          error = assert_raises(ActiveRecord::StatementInvalid, name) { Rowshape.plant(model, row) }
          refute_nil error.cause, name
        end
        raise ActiveRecord::Rollback
      end
    end
  end

  def test_the_database_refuses_what_it_refuses
    assert_raises(ActiveRecord::NotNullViolation) { Rowshape.plant(Notice, {"copies" => nil}) }
    assert_raises(ActiveRecord::CheckViolation) { Rowshape.plant(Notice, {"copies" => 13}) }
    assert_equal 0, Notice.count
  end

  class Extra < ActiveRecord::Base
  end

  # A column of a type only this database has gets its kind, and a value
  # planted in it reads back as its class.
  def test_a_column_type_only_some_databases_have_is_read_as_its_kind
    Library::SOME_TYPES.each do |name, entry|
      next unless entry.fetch(:on).include?(Library::DATABASE)

      ActiveRecord::Schema.define { create_table(:extras, force: true) { _1.column :value, entry.fetch(:type), **entry.fetch(:options, {}) } }
      Extra.reset_column_information
      Rowshape.plant(Extra, {"value" => entry.fetch(:value)})
      census = Rowshape.scan([Extra], rule: false).table("extras")
      assert_equal [entry.fetch(:kind), [entry.fetch(:klass)]], [census.table.column("value").kind, census.counts.keys.map { _1.to_h.fetch("value") }], name
    end
  end

  # An integer column whose values the code lists: an integer enum, and an
  # inclusion validator with a list.
  class Shelf < ActiveRecord::Base
    enum :state, {open: 0, closed: 1}
    validates :floor, inclusion: {in: [1, 2]}
  end

  def test_an_integer_column_the_code_lists_is_read_as_listed_and_planted_as_an_integer
    ActiveRecord::Schema.define do
      create_table :shelves, force: true do |t|
        t.integer :state
        t.integer :floor
      end
    end
    Shelf.reset_column_information
    assert_equal [column("state", :integer, listed: %w[0 1]), column("floor", :integer, listed: %w[1 2])], Rowshape::Source::ActiveRecord.table(Shelf).columns
    [{"state" => 1, "floor" => 2}, {"state" => 5, "floor" => 3}].each { Rowshape.plant(Shelf, _1) }
    census = Rowshape.scan([Shelf]).table("shelves")
    assert_equal [[%w[state =1], %w[floor =2], %w[rule ok]], [["state", "not listed"], ["floor", "not listed"], %w[rule floor:inclusion]]], census.counts.keys.map(&:key)
    Shelf.delete_all
    census.smallest_rows.each_value { Rowshape.plant(Shelf, _1) }
    assert_equal census.counts.keys, Rowshape.scan([Shelf]).table("shelves").counts.keys
  end

  def test_a_row_names_its_own_id_or_takes_the_next
    assert_equal [40, 41], [Rowshape.plant(Notice, {"id" => 40, "copies" => 1}).id, Rowshape.plant(Notice, {"copies" => 1}).id]
  end

  def test_symbol_and_string_keys_name_the_same_columns_including_the_primary_key
    record = Rowshape.plant(Notice, {id: 40, "copies" => 2})
    assert_equal [40, 2], [record.id, record.copies]
    assert_equal 3, Rowshape.plant(Notice, {copies: 3}).copies
  end

  def test_a_name_that_is_no_column_is_refused
    error = assert_raises(Rowshape::Error) { Rowshape.plant(Notice, {"copies" => 1, "title" => "a"}) }
    assert_equal "notices has no column title", error.message
  end

  # MariaDB keeps a JSON column as text with a check, which its driver and
  # the schema call text, and an app there declares the attribute json. The
  # code reads such a column as JSON, so the scan does, and a plant writes
  # a document as JSON text, which the check takes.
  class Memo < ActiveRecord::Base
    attribute :body, ActiveRecord::Type::Json.new
  end

  def test_a_text_column_the_model_declares_json_is_read_and_planted_as_json
    ActiveRecord::Schema.define { create_table(:memos, force: true) { _1.text :body } }
    Memo.reset_column_information
    assert_equal :json, Rowshape::Source::ActiveRecord.table(Memo).column("body").kind
    memo = Rowshape.plant(Memo, {"body" => {"a" => [1]}})
    assert_equal [%({"a":[1]}), {"a" => [1]}], [stored(Memo, memo.id).fetch("body"), memo.body]
    assert_equal ["object 1"], Rowshape.scan([Memo]).table("memos").counts.keys.map { _1.to_h.fetch("body") }
  end

  def test_it_refuses_to_run_in_production
    Object.const_set(:Rails, Module.new { def self.env = ActiveSupport::StringInquirer.new("production") })
    error = assert_raises(Rowshape::InProduction) { Rowshape.plant(Notice, {"copies" => 1}) }
    assert_equal "Rowshape.plant writes rows that today's code does not make, and a production database is no place for them", error.message
    assert_equal 0, Notice.count
  ensure
    Object.send(:remove_const, :Rails)
  end
end
