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
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    Library.create_schema
    ActiveRecord::Schema.define do
      create_table :notices do |t|
        t.date :due_on
        t.time :opens_at
        t.integer :copies, null: false
        t.check_constraint "copies <> 13", name: "no_thirteen"
      end
    end
  end

  def stored(model, id) = model.connection.select_one("SELECT * FROM #{model.table_name} WHERE id = #{id}")

  # Every shape of the copy, with its values drawn inside each class,
  # planted and read back, has the same shape: the class of each column,
  # the order of each pair of times, and what today's rules say.
  def test_a_planted_row_reads_back_as_the_shape_it_was_drawn_from
    Library.today!
    Library.legacy!
    {Member => "members", Loan => "loans"}.each do |model, name|
      census = Rowshape.scan([model], children: false).table(name)
      features = Rowshape.features(census.table)
      Hegel.test(test_cases: 100) do |tc|
        shape = tc.draw(sampled_from(census.counts.keys))
        row = tc.draw(Hegel::Generators.composite { census.row(shape, Rowshape::Hegel::Draws.new(_1)) })
        model.transaction do
          record = Rowshape.plant(model, row)
          assert_equal shape, Rowshape::Shape.new(features: features.call([record]).first), row.inspect
          raise ActiveRecord::Rollback
        end
      end
    end
  end

  def test_a_planted_row_keeps_what_the_model_would_rewrite_and_skips_its_callbacks
    Member.after_create { raise "a callback ran" }
    member = Rowshape.plant(Member, {"name" => " a ", "plan" => "gold", "fines_cents" => "x", "preferences" => "null", "created_at" => "x", "updated_at" => "2000-01-02T00:00:01Z"})
    assert_equal [Member, " a "], [member.class, member.name]
    assert_equal({"id" => member.id, "name" => " a ", "plan" => "gold", "fines_cents" => "x", "preferences" => "null", "created_at" => "x", "updated_at" => "2000-01-02 00:00:01"}, stored(Member, member.id))
  ensure
    Member.reset_callbacks(:create)
  end

  # A row from gaps or rows holds its times as ISO 8601 text, and one from
  # a census as Time. Either is written the way ActiveRecord writes the
  # column's type, so a query compares it with the rows the test made.
  def test_a_time_is_written_as_the_column_writes_it
    notice = Rowshape.plant(Notice, {"due_on" => Time.utc(2000, 1, 2, 3), "opens_at" => "2000-01-01T10:00:01Z", "copies" => 0})
    assert_equal({"id" => notice.id, "due_on" => "2000-01-02", "opens_at" => "2000-01-01 10:00:01", "copies" => 0}, stored(Notice, notice.id))
    assert_equal [notice], Notice.where(due_on: Date.new(2000, 1, 2)).to_a
  end

  def test_the_database_refuses_what_it_refuses
    assert_raises(ActiveRecord::NotNullViolation) { Rowshape.plant(Notice, {"copies" => nil}) }
    assert_raises(ActiveRecord::CheckViolation) { Rowshape.plant(Notice, {"copies" => 13}) }
    assert_equal 0, Notice.count
  end

  def test_a_row_names_its_own_id_or_takes_the_next
    assert_equal [40, 41], [Rowshape.plant(Notice, {"id" => 40, "copies" => 1}).id, Rowshape.plant(Notice, {"copies" => 1}).id]
  end

  def test_a_name_that_is_no_column_is_refused
    error = assert_raises(Rowshape::Error) { Rowshape.plant(Notice, {"copies" => 1, "title" => "a"}) }
    assert_equal "notices has no column title", error.message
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
