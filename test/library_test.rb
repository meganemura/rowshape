# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/library"

class LibraryTest < Minitest::Test
  def setup
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    Library.create_schema
    Library.today!
  end

  def gap_lines(prod, now) = prod.tables.keys.sort.flat_map { (prod.table(_1) - now.table(_1)).lines }

  def test_the_gaps_of_a_copy_with_rows_older_code_left
    now = Rowshape.scan([Member, Loan])
    Library.legacy!
    prod = Rowshape.scan([Member, Loan])
    assert_equal [
      "loans feature renewals <min rows=1",
      "loans feature rule renewals:greater_than_or_equal_to rows=1",
      "loans candidate pair lost true + returned_at set rows=1",
      "loans row rule=renewals:greater_than_or_equal_to {\"member_id\":1,\"title\":\"ああ\",\"renewals\":-1,\"lost\":false,\"returned_at\":null}",
      "loans row rule=ok {\"member_id\":1,\"title\":\"aa\",\"renewals\":0,\"lost\":true,\"returned_at\":\"2000-01-01T00:00:00Z\"}",
      "members feature fines_cents >max rows=1",
      "members feature name empty rows=1",
      "members feature name len 2+ [ascii] pad rows=1",
      "members feature name len >20 [ascii] rows=1",
      "members feature plan not listed rows=1",
      "members feature rule fines_cents:less_than_or_equal_to rows=1",
      "members feature rule name:blank rows=1",
      "members feature rule name:too_long rows=1",
      "members feature rule plan:inclusion rows=1",
      "members row rule=name:blank {\"name\":\"\",\"plan\":\"plus\",\"fines_cents\":1}",
      "members row rule=fines_cents:less_than_or_equal_to {\"name\":\"a 0\",\"plan\":\"basic\",\"fines_cents\":5001}",
      "members row rule=plan:inclusion {\"name\":\"aa\",\"plan\":\"a\",\"fines_cents\":1}",
      "members row rule=name:too_long {\"name\":\"aaaaaaaaaaaaaaaaaaaaa\",\"plan\":\"plus\",\"fines_cents\":1}",
      "members row rule=ok {\"name\":\"a \",\"plan\":\"basic\",\"fines_cents\":0}"
    ], gap_lines(prod, now)
    assert_empty gap_lines(now, now)
  end

  # A smallest row, loaded the way the database would hand it back, has
  # the same shape as the rows it stands for, the rule's verdict included.
  def test_the_smallest_row_of_each_shape_keeps_its_shape_on_the_real_model
    Library.legacy!
    { Member => "members", Loan => "loans" }.each do |model, name|
      census = Rowshape.scan([model]).table(name)
      features = Rowshape.features(census.table)
      census.smallest_rows.each do |shape, row|
        record = model.instantiate(row.transform_values { _1.is_a?(Time) ? _1.iso8601 : _1 })
        assert_equal shape, Rowshape::Shape.new(features: features.call(record)), row.inspect
      end
    end
  end

  def test_the_table_the_scan_reads_from_the_models
    assert_equal [
      column("name", :string, max_length: 20),
      column("plan", :string, listed: %w[basic plus]),
      column("fines_cents", :integer, min: 0, max: 5000)
    ], Rowshape::Source::ActiveRecord.table(Member).columns
    assert_equal %i[reference string integer boolean time], Rowshape::Source::ActiveRecord.table(Loan).columns.map(&:kind)
  end

  def test_the_scan_writes_nothing
    Member.after_find { update_columns(fines_cents: 1) }
    assert_raises(ActiveRecord::ReadOnlyError) { Rowshape.scan([Member]) }
  ensure
    Member.reset_callbacks(:find)
  end

  def test_each_result_streams_ids_and_keys_in_id_order
    results = []
    Rowshape::Source::ActiveRecord.each_result(Loan, ->(loan) { loan.title }) { results << _1 }
    assert_equal [1, 2, 3, 4, 5], results.map { _1[:id] }
    assert_equal({table: "loans", id: 1, key: "Dune"}, results.first)
  end
end
