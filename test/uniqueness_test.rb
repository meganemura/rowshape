# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/library"

# A badge's code is unique, by a validator and no index, the way older
# tables often are. Validated outside a scan, the validator asks the table
# for each row.
class Badge < ActiveRecord::Base
  validates :code, presence: true, uniqueness: true

  # When set, each validation of a badge also validates the first badge in
  # a fiber of its own, and keeps whether that found the code taken.
  class << self
    attr_accessor :peers
  end

  # The peer's own validation does not validate a peer in turn.
  validate do
    peers = Badge.peers or next
    Badge.peers = nil
    peers << Fiber.new { Badge.order(:id).first.then { !_1.valid? && _1.errors.of_kind?(:code, :taken) } }.resume
  ensure
    Badge.peers = peers
  end
end

# While the scan reads the rule, no uniqueness validator queries, and its
# verdicts are the ones a uniqueness validator never changed: taken is
# about other rows, and a verdict leaves it out.
class UniquenessTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    ActiveRecord::Schema.define do
      create_table(:badges, force: true) { |t| t.string :code }
    end
    Badge.reset_column_information
    Badge.insert_all([{code: "a"}, {code: "a"}, {code: ""}, {code: "b"}])
  end

  def teardown
    Badge.peers = nil
  end

  # The names of the statements ActiveRecord sends while +block+ runs.
  def statements(&block)
    names = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| names << payload[:name] }
    block.call
    names
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  def verdicts(file) = file.table("badges").counts.each_with_object(Hash.new(0)) { |(shape, count), sum| sum[shape.to_h.fetch("rule")] += count }

  def test_the_scan_sends_no_uniqueness_query_and_its_verdicts_are_as_before
    file = nil
    names = statements { file = Rowshape.scan([Badge]) }
    assert_equal({"ok" => 3, "code:blank" => 1}, verdicts(file))
    assert_empty names.grep(/Exists\?/)
    assert_equal ["Rowshape scan"], names.uniq

    # Outside the scan the validator queries, and finds the code taken.
    badge = Badge.order(:id).first
    assert_equal ["Badge Exists?"], statements { badge.valid? }.grep(/Exists\?/)
    assert badge.errors.of_kind?(:code, :taken)
  end

  def test_an_exception_restores_the_enclosing_uniqueness_check
    badge = Badge.order(:id).first
    source = Rowshape::Source::ActiveRecord
    assert_raises(RuntimeError) do
      source.unqueried do
        assert_raises(ArgumentError) { source.unqueried { raise ArgumentError } }
        assert badge.valid?
        raise "stop the scan"
      end
    end
    refute badge.valid?
    assert badge.errors.of_kind?(:code, :taken)
  end

  # The flag is the fiber's, so another fiber, or a thread, that validates
  # while the scan runs finds the code taken as the app does.
  def test_another_fiber_validates_as_the_app_does
    Badge.peers = []
    Rowshape.scan([Badge])
    assert_equal [true] * 4, Badge.peers
  end
end
