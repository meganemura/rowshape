# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/catalog"

# A scan of a part of a table: by a key of one column or several, of
# numbers or of text, between two keys.
class PartsTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    Catalog.create_schema
    Library.today!
    Catalog.today!
  end

  def keys(model, size: 1000, part: Rowshape::Part::WHOLE)
    keys = []
    Rowshape::Source::ActiveRecord.each_batch(model, records: false, size:, part:) do |rows|
      keys.concat(rows.map { _1.attributes_before_type_cast.values_at(*Array(model.primary_key)) })
    end
    keys
  end

  # Holds of member 1 and 2 on every item, so a page of two ends inside a
  # member's holds.
  def more_holds
    Item.find_each { |item| [1, 2].each { Hold.find_or_create_by!(member_id: _1, item_id: item.id) { |hold| hold.placed_at = Time.utc(2026) } } }
  end

  def test_a_key_of_text_and_a_key_of_two_columns_read_every_row_once_in_key_order
    more_holds
    assert_equal Card.order(:number).pluck(:number).map { [_1] }, keys(Card, size: 2)
    assert_equal Hold.order(:member_id, :item_id).pluck(:member_id, :item_id), keys(Hold, size: 2)
    assert_equal Hold.count, Rowshape.scan([Hold], batch: 2).table("holds").rows
  end

  # The key is what tells rows apart, so it is no column of a shape.
  def test_every_column_of_the_key_is_left_out
    assert_equal %w[member_id holder], Rowshape::Source::ActiveRecord.table(Card).columns.map(&:name)
    assert_equal %w[placed_at], Rowshape::Source::ActiveRecord.table(Hold).columns.map(&:name)
  end

  def test_a_table_with_no_primary_key_is_refused
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Visit]) }
    assert_equal "visits has no primary key, and a scan pages by it", error.message
  end

  def test_a_part_reads_the_keys_from_its_start_up_to_its_end
    part = ->(from, to) { Rowshape::Part.new(from:, to:) }
    assert_equal [[2], [3], [4]], keys(Member, part: part.(2, 5))
    assert_equal [[5], [6]], keys(Member, part: part.(5, nil))
    assert_equal [[1]], keys(Member, part: part.(nil, 2))
    assert_equal %w[C-0002 C-0003 C-0004].map { [_1] }, keys(Card, size: 2, part: part.("C-0002", "C-0005"))
    more_holds
    assert_equal Hold.where(member_id: 2...).order(:member_id, :item_id).pluck(:member_id, :item_id), keys(Hold, size: 3, part: part.(2, nil))
    assert_equal 3, Rowshape.scan([Member], from: 2, to: 5).table("members").rows
  end

  def test_a_bound_an_integer_key_cannot_read_is_refused
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Member], from: "two") }
    assert_equal "members.id is an integer, and two is none", error.message
  end

  # Ranges laid end to end, of any page size, read each row once, in key
  # order, as one read of the whole table does.
  def test_ranges_laid_end_to_end_read_each_row_once
    more_holds
    Hegel.test(test_cases: 50) do |tc|
      model = tc.draw(sampled_from([Member, Card, Hold]))
      whole = keys(model)
      cuts = tc.draw(arrays(sampled_from(whole.map(&:first)), max_size: 4)).uniq.sort
      size = tc.draw(integers(min_value: 1, max_value: 4))
      parts = ([nil] + cuts).zip(cuts + [nil]).map { |from, to| Rowshape::Part.new(from:, to:) }
      assert_equal whole, parts.flat_map { keys(model, size:, part: _1) }
    end
  end
end
