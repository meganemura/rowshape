# frozen_string_literal: true

require "test_helper"
require "rowshape/hegel"

class OrderTest < Minitest::Test
  NAMES = %w[created_at updated_at borrowed_at due_at returned_at].freeze

  def table(*names) = Rowshape::Table.new(name: "loans", columns: names.map { column(_1, :time) })

  def test_the_shape_of_a_row_builds_a_smallest_and_a_drawn_row_of_the_same_shape
    Hegel.test(test_cases: 500) do |tc|
      names = tc.draw(sets(sampled_from(NAMES), min_size: 2, max_size: 4)).to_a
      table = table(*names)
      columns = Rowshape::Features::Columns.new(table)
      shape = Rowshape::Shape.new(features: columns.of(names.to_h { [_1, Draw.raw(tc, table.column(_1))] }))
      census = Rowshape::Census.new(table:, counts: {shape => 1})
      smallest = census.row(shape)
      assert_equal shape.features, columns.of(smallest), smallest.inspect
      drawn = tc.draw(Rowshape::Hegel.rows(census))
      assert_equal shape.features, columns.of(drawn), drawn.inspect
    end
  end

  # The times of a row make the same choices whatever their values, as a
  # single value does.
  def test_the_choices_the_times_of_a_row_make_depend_on_its_shape_alone
    Hegel.test(test_cases: 300) do |tc|
      names = tc.draw(sets(sampled_from(NAMES), min_size: 2, max_size: 4)).to_a
      table = table(*names)
      shape = Rowshape::Shape.new(features: Rowshape::Features::Columns.new(table).of(names.to_h { [_1, Draw.raw(tc, table.column(_1))] }))
      census = Rowshape::Census.new(table:, counts: {shape => 1})
      least = Calls.new(Rowshape::Kinds::Least)
      census.row(shape, least)
      drawn = tc.draw(Hegel::Generators.composite { |source| Calls.new(Rowshape::Hegel::Draws.new(source)).tap { census.row(shape, _1) } })
      assert_equal least.calls, drawn.calls, shape.key
    end
  end

  def test_each_pair_of_times_in_column_order_but_created_at_with_updated_at
    assert_equal(
      [%w[created_at borrowed_at], %w[updated_at borrowed_at]],
      table("created_at", "updated_at", "borrowed_at").time_pairs.map { |pair| pair.map(&:name) }
    )
  end

  def test_the_order_of_two_times_whatever_form_the_driver_hands_them_in
    columns = Rowshape::Features::Columns.new(table("borrowed_at", "returned_at", "due_at"))
    features = columns.of({"borrowed_at" => "2026-12-02 10:00:00.000001", "returned_at" => Time.utc(2026, 12, 2, 10), "due_at" => "2026-12-02T19:00:00+09:00"})
    assert_equal ["borrowed_at <=> returned_at after", "borrowed_at <=> due_at after", "returned_at <=> due_at same"], features.drop(3).map(&:to_s)
    features = columns.of({"borrowed_at" => Date.new(2026, 12, 2), "returned_at" => nil, "due_at" => "x"})
    assert_equal ["borrowed_at set", "returned_at nil", "due_at not time", "borrowed_at <=> returned_at n/a", "borrowed_at <=> due_at n/a", "returned_at <=> due_at n/a"], features.map(&:to_s)
  end

  def test_partial_dates_are_not_times_but_a_time_without_a_date_is
    assert_nil Rowshape::Kinds::Moment.at("4 July")
    assert_nil Rowshape::Kinds::Moment.at("July 2026")
    assert_equal Time.utc(2000, 1, 1, 10), Rowshape::Kinds::Moment.at("10:00:00")
  end

  def test_an_unknown_zone_is_not_a_missing_offset
    columns = Rowshape::Features::Columns.new(table("borrowed_at", "returned_at", "due_at"))
    features = columns.of({"borrowed_at" => "10:00:00", "returned_at" => "10:00:00 UNKNOWN", "due_at" => "19:00:00+09:00"})
    assert_equal ["borrowed_at set", "returned_at not time", "due_at set", "borrowed_at <=> returned_at n/a", "borrowed_at <=> due_at same", "returned_at <=> due_at n/a"], features.map(&:to_s)
  end

  # Ranks 0, 1, and 1: a step of a day and a second keeps the order in a
  # date column and in a time-of-day column too.
  def test_the_smallest_row_puts_each_rank_a_day_and_a_second_after_the_last
    table = table("borrowed_at", "returned_at", "due_at")
    shape = shape(%w[borrowed_at set], %w[returned_at set], %w[due_at set], ["borrowed_at <=> returned_at", "before"], ["borrowed_at <=> due_at", "before"], ["returned_at <=> due_at", "same"])
    later = Time.utc(2000, 1, 2, 0, 0, 1)
    assert_equal({"borrowed_at" => Time.utc(2000, 1, 1), "returned_at" => later, "due_at" => later}, Rowshape::Census.empty(table).row(shape))
  end

  def test_a_shape_no_row_can_have_raises_rather_than_building_a_wrong_row
    census = Rowshape::Census.empty(table("borrowed_at", "returned_at", "due_at"))
    cycle = shape(%w[borrowed_at set], %w[returned_at set], %w[due_at set], ["borrowed_at <=> returned_at", "before"], ["borrowed_at <=> due_at", "after"], ["returned_at <=> due_at", "before"])
    error = assert_raises(Rowshape::Unsatisfiable) { census.row(cycle) }
    assert_equal "loans has no row with borrowed_at <=> returned_at before, borrowed_at <=> due_at after, returned_at <=> due_at before", error.message
    missing = shape(%w[borrowed_at set], %w[returned_at nil], ["borrowed_at <=> returned_at", "before"])
    error = assert_raises(Rowshape::Unsatisfiable) { census.row(missing) }
    assert_equal "loans has no row with borrowed_at <=> returned_at before, borrowed_at set, and returned_at nil", error.message
  end
end
