# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/library"
require_relative "fixtures/library/catalog"

# The rule reads each row's parents as the app's validations ask for
# them, and the scan loads them for a batch at once: a Rails app requires
# every belongs_to, so each row's validation asked for each parent with a
# query of its own, which on a server was most of a scan's time.
class RuleParentsTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    Catalog.create_schema
    Library.today!
  end

  # A loan as a Rails app declares it: its member is required, and a
  # validator reads the member.
  class Lent < ActiveRecord::Base
    self.table_name = "loans"
    belongs_to :member, optional: false
    validate { errors.add(:returned_at, :member_closed) if member&.closed? && returned_at.nil? }
  end

  # A hold of an item, which older code could leave as a class the code
  # no longer has, and of a member.
  class Held < ActiveRecord::Base
    self.table_name = "holds"
    self.primary_key = %w[member_id item_id]
    belongs_to :member, optional: false
    belongs_to :item, optional: false
    validate { errors.add(:placed_at, :not_a_book) unless item.is_a?(Book) }
  end

  # A loan as plain ActiveRecord declares it: no validator names its
  # member, so the rule has no parent to read.
  class Borrowed < ActiveRecord::Base
    self.table_name = "loans"
    belongs_to :member, optional: true
  end

  def loads(&block)
    names = Hash.new(0)
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| names[payload[:name]] += 1 if payload[:name].to_s.end_with?(" Load") }
    block.call
    names
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
  end

  def verdicts(census) = census.counts.each_with_object(Hash.new(0)) { |(shape, count), sums| sums[shape.to_h.fetch("rule")] += count }

  def test_the_rule_reads_the_parents_of_a_batch_with_one_query_per_association
    Library.legacy!
    census = nil
    queries = loads { census = Rowshape.scan([Lent], batch: 3).table("loans") }
    assert_equal({"ok" => 6, "returned_at:member_closed" => 1}, verdicts(census))
    assert_equal({"Member Load" => 3}, queries)
  end

  def test_a_parent_no_validator_names_is_not_loaded
    Library.legacy!
    census = nil
    queries = loads { census = Rowshape.scan([Borrowed], batch: 3).table("loans") }
    assert_equal({"ok" => 7}, verdicts(census))
    assert_equal({}, queries)
  end

  # A parent of a class the code no longer has cannot be loaded for the
  # batch, so each row of that batch reads its own, as the app does, and
  # its verdict is the error the app raises on it.
  def test_a_parent_that_cannot_be_loaded_is_read_by_its_own_row
    Catalog.today!
    Catalog.legacy!
    census = nil
    queries = loads { census = Rowshape.scan([Held], batch: 100).table("holds") }
    assert_equal({"placed_at:not_a_book" => 2, "ok" => 4, "raised ActiveRecord::SubclassNotFound" => 1}, verdicts(census))
    assert_equal({"Member Load" => 1, "Item Load" => 8}, queries)
  end

  # Of a batch of many rows, only the few beside the one whose parent
  # cannot be loaded read their own parents: the others are loaded in
  # halves of the batch.
  def test_a_parent_that_cannot_be_loaded_costs_a_few_loads_of_its_batch
    Catalog.today!
    Catalog.legacy!
    Library.on(18) { 40.times { |at| Hold.create!(member_id: 4, item: Book.create!(title: "Atlas #{at}", pages: 10), placed_at: Time.current) } }
    census = nil
    queries = loads { census = Rowshape.scan([Held], batch: 100).table("holds") }
    assert_equal({"placed_at:not_a_book" => 2, "ok" => 44, "raised ActiveRecord::SubclassNotFound" => 1}, verdicts(census))
    assert_equal({"Member Load" => 1, "Item Load" => 16}, queries)
  end
end
