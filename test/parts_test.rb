# frozen_string_literal: true

require "test_helper"
require "active_record"
require "tmpdir"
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

  def test_sampling_uses_the_whole_key_in_order_even_across_short_pages
    more_holds
    part = Rowshape::Part.new(sample: 2)
    expected = Hold.order(:member_id, :item_id).pluck(:member_id, :item_id).select { part.sampled?(_1) }
    assert_equal expected, keys(Hold, size: 1, part:)
    assert_equal expected, keys(Hold, size: 3, part:)
  end

  # A row of a shape holds no key, so a key the database does not make is
  # the test's to give, and the record comes back by it.
  def test_a_row_is_planted_with_the_key_the_test_gives
    holds = Rowshape.scan([Hold]).table("holds")
    hold = Rowshape.plant(Hold, holds.row(holds.counts.keys.first).merge("member_id" => 2, "item_id" => 3))
    assert_equal [[2, 3], Time.utc(2000)], [hold.id, hold.placed_at]
    cards = Rowshape.scan([Card], rule: false).table("cards")
    row = cards.row(cards.counts.keys.first).merge("member_id" => 1)
    assert_equal "T-1", Rowshape.plant(Card, row.merge("number" => "T-1")).id
    assert_raises(ActiveRecord::NotNullViolation) { Rowshape.plant(Card, row) }
  end

  # The key is what tells rows apart, so it is no column of a shape.
  def test_every_column_of_the_key_is_left_out
    assert_equal %w[member_id holder kind canceled_at], Rowshape::Source::ActiveRecord.table(Card).columns.map(&:name)
    assert_equal %w[placed_at card_number], Rowshape::Source::ActiveRecord.table(Hold).columns.map(&:name)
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

  # A card's number as a key type that casts what is not a card's number
  # to nil, as Postgres's uuid casts a number. A bound cast to nil would
  # read no row in every part, and a scan of parts would lose the table
  # without a word, so the bound is refused before any row is read.
  class CardNumber < ActiveRecord::Type::String
    def type = :card_number

    def cast(value) = value.to_s.start_with?("C-") ? super : nil
  end

  class NumberedCard < ActiveRecord::Base
    self.table_name = "cards"
    self.primary_key = "number"
    attribute :number, CardNumber.new
  end

  def test_a_bound_a_key_casts_to_no_key_is_refused
    progress = ->(name, _) { flunk "read #{name}" }
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Member, NumberedCard], to: 3, progress:) }
    assert_equal "cards.number holds card_number keys, and 3 is none", error.message
    assert_equal 2, Rowshape.scan([NumberedCard], from: "C-0005").table("cards").rows
  end

  # How the file writes a count, and so what a count read back is.
  def floor(count) = count < Rowshape::ShapeFile::FLOOR ? 1 : count

  # Members or loans of the copy's shapes, drawn, planted, and scanned in
  # ranges laid end to end, whole or as a sample. A loan names a member
  # who is active, closed, discarded, or gone, so its parent features take
  # each of their classes. Added in memory, the ranges' counts are the
  # counts of one scan. Through files, which write a count under 5 as 1,
  # a merged count is the floor of the sum of the parts' floors: never
  # above what one scan writes, and the same wherever no part holds a
  # shape 2 to 4 times, where the merged file is one scan's file byte for
  # byte. A sample holds no shape the table does not, and no more rows of
  # one.
  def test_ranges_merged_give_the_file_of_one_scan_but_for_banded_counts
    Library.legacy!
    members = Member.ids + [Member.maximum(:id) + 1]
    named = {Member => [], Loan => ["loans.member.deleted_at"]}
    scan = ->(model, **part) { Rowshape.scan([model], children: false, parent_columns: named.fetch(model), **part) }
    copies = named.keys.to_h { [_1, scan.(_1).table(_1.table_name)] }
    Dir.mktmpdir("rowshape") do |dir|
      Hegel.test(test_cases: 40) do |tc|
        model = tc.draw(sampled_from(named.keys))
        copy = copies.fetch(model)
        name = model.table_name
        model.transaction do
          model.delete_all
          # Runs of one shape, and cuts at the start of a run or anywhere,
          # so a part often holds a shape once or 5 times or more.
          runs = tc.draw(arrays(tuples(sampled_from(copy.counts.keys), sampled_from([1, 2, 5, 6]), sampled_from(members)), max_size: 8))
          starts = runs.map do |shape, times, member|
            row = model == Loan ? copy.row(shape).merge("member_id" => member) : copy.row(shape)
            times.times.map { Rowshape.plant(model, row).id }.first
          end
          ids = model.order(:id).pluck(:id)
          cuts = tc.draw(arrays(one_of(sampled_from([0] + starts), sampled_from([0] + ids)), max_size: 4)).uniq.sort
          sample = tc.draw(sampled_from([nil, 2, 3]))
          whole = scan.(model, sample:)
          parts = ([nil] + cuts).zip(cuts + [nil]).map { |from, to| scan.(model, from:, to:, sample:) }
          assert_equal whole.table(name), parts.map { _1.table(name) }.reduce(:+)
          every = scan.(model).table(name).counts
          whole.table(name).counts.each { |shape, count| assert_operator count, :<=, every.fetch(shape) }

          paths = parts.each_with_index.map { |part, at| File.join(dir, "#{at}.json").tap { part.write(_1) } }
          merged = Rowshape.merge(paths)
          one = Rowshape::ShapeFile.parse(whole.to_json).table(name).counts
          assert_equal one.keys.sort_by(&:key), merged.table(name).counts.keys.sort_by(&:key)
          merged.table(name).counts.each do |shape, count|
            assert_equal parts.filter_map { _1.table(name).counts[shape] }.sum { floor(_1) }, count
            assert_operator floor(count), :<=, one.fetch(shape)
          end
          banded = parts.any? { |part| part.table(name).counts.values.any? { floor(_1) != _1 } }
          assert_equal whole.to_json, merged.to_json unless banded
          raise ActiveRecord::Rollback
        end
      end
    end
  end

  # A sample takes a row by a digest of its key, so it takes the same rows
  # on every run, in every range, and on every database.
  def test_a_sample_takes_rows_by_their_key
    assert_equal [2, 4, 7, 9, 10, 11, 12], (1..12).select { Rowshape::Part.new(sample: 2).sampled?([_1]) }
    assert_equal [6, 8, 9, 10, 12], (1..12).select { Rowshape::Part.new(sample: 3).sampled?([_1]) }
    file = Rowshape.scan([Member, Card], sample: 2)
    assert_equal [2, 2, 2], [file.table("members").rows, file.table("cards").rows, file.table("cards").sample]
    assert_equal "a sample is 1 row in 2 or more, not in 1", assert_raises(Rowshape::Error) { Rowshape.scan([Member], sample: 1) }.message
  end

  def test_a_file_says_first_which_tables_it_holds_a_sample_of
    file = Rowshape.scan([Member, Loan], sample: 2)
    assert_equal [2, 2], Rowshape::ShapeFile.parse(file.to_json).tables.values.map(&:sample)
    assert_equal [%(    "loans": {), %(      "sample": 2,), %(      "columns": [)], file.to_json.lines(chomp: true)[4, 3]
    assert_nil Rowshape::ShapeFile.parse(Rowshape.scan([Loan]).to_json).table("loans").sample
  end

  def test_files_that_describe_a_table_differently_are_refused
    Dir.mktmpdir("rowshape") do |dir|
      write = ->(name, file) { File.join(dir, name).tap { file.write(_1) } }
      plain = write.("plain.json", Rowshape.scan([Member]))
      keyed = write.("keyed.json", Rowshape.scan([Member], keys: ["members.preferences"]))
      alone = write.("alone.json", Rowshape.scan([Member], children: false))
      sampled = write.("sampled.json", Rowshape.scan([Member], sample: 2))
      loans = write.("loans.json", Rowshape.scan([Loan]))
      # The first file need not hold the table that differs.
      assert_equal "members differs: sample none in #{plain}, 1/2 in #{sampled}", assert_raises(Rowshape::Error) { Rowshape.merge([loans, plain, sampled]) }.message
      orphans = write.("orphans.json", Rowshape.scan([Loan], parents: false))
      deleted = write.("deleted.json", Rowshape.scan([Loan], parent_columns: ["loans.member.deleted_at"]))
      assert_equal "members differs: sample none in #{plain}, 1/2 in #{sampled}", assert_raises(Rowshape::Error) { Rowshape.merge([plain, sampled]) }.message
      assert_equal "members differs: column preferences keys false in #{plain}, true in #{keyed}", assert_raises(Rowshape::Error) { Rowshape.merge([plain, keyed]) }.message
      assert_equal "scan differs: children true in #{plain}, false in #{alone}", assert_raises(Rowshape::Error) { Rowshape.merge([plain, alone]) }.message
      assert_equal "scan differs: parents true in #{loans}, false in #{orphans}", assert_raises(Rowshape::Error) { Rowshape.merge([loans, orphans]) }.message
      # A file of no rule would add shapes with no rule to shapes with one.
      bare = write.("bare.json", Rowshape.scan([Member], rule: false))
      assert_equal "scan differs: rule true in #{plain}, false in #{bare}", assert_raises(Rowshape::Error) { Rowshape.merge([plain, bare]) }.message
      # A sum of hidden counts and counted ones would say how many rows
      # hold a shape the hidden file holds.
      hidden = write.("hidden.json", Rowshape.scan([Member], counts: :hidden))
      assert_equal "scan differs: counts banded in #{plain}, hidden in #{hidden}", assert_raises(Rowshape::Error) { Rowshape.merge([plain, hidden]) }.message
      assert_equal "loans differs: parent member columns plan, status in #{loans}, plan, status, deleted_at in #{deleted}",
        assert_raises(Rowshape::Error) { Rowshape.merge([loans, deleted]) }.message
      old = File.join(dir, "old.json").tap { File.write(_1, %({"version":1,"tables":{}})) }
      assert_equal "#{old}: not a rowshape file: version 1, expected 8", assert_raises(Rowshape::Error) { Rowshape.merge([plain, old]) }.message
      error = assert_raises(Rowshape::Error) { Rowshape.scan([Member]).table("members") + Rowshape.scan([Member], keys: ["members.preferences"]).table("members") }
      assert_equal "members differs: column preferences keys false in one, true in the other", error.message
      census = Rowshape.load(loans).table("loans")
      member = census.table.parents.fetch(0)
      older = member.with(columns: member.columns.map { _1.name == "status" ? _1.with(listed: %w[active]) : _1 })
      error = assert_raises(Rowshape::Error) { census + census.with(table: census.table.with(parents: [older])) }
      assert_equal %(loans differs: parent member column status listed ["active","closed"] in one, ["active"] in the other), error.message
    end
  end

  # Each part counts the rows of its own that break a constraint, so the
  # counts add up. A part that could not count one leaves it not counted,
  # and parts that count other constraints were read by other code.
  def test_constraints_of_parts_add_up
    members = Rowshape.scan([Member], columns: false, children: false, parents: false).table("members")
    unique = Rowshape::Constraint.new(name: "members uniqueness name", broken: 2, reason: nil)
    null = Rowshape::Constraint.new(name: "members.preferences not null", broken: 3, reason: nil)
    first = members.with(constraints: [unique, null])
    second = members.with(constraints: [unique.with(broken: 0), null.with(broken: nil, reason: "raised ActiveRecord::StatementInvalid")])
    assert_equal [unique, null.with(broken: nil, reason: "raised ActiveRecord::StatementInvalid")], (first + second).constraints
    assert_equal [unique.with(broken: 4), null.with(broken: 6)], (first + first).constraints
    error = assert_raises(Rowshape::Error) { first + members.with(constraints: [unique]) }
    assert_equal "members differs: constraints members uniqueness name, members.preferences not null in one, members uniqueness name in the other", error.message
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
