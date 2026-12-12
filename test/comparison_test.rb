# frozen_string_literal: true

require "test_helper"

# Files of two versions of the code: each difference of the declarations
# is a line, and a feature is a gap only where both sides mean the same
# values by its class.
class ComparisonTest < Minitest::Test
  def census(table, *shapes) = Rowshape::Census.new(table:, counts: shapes.to_h { [_1, 1] })

  def members(*columns, children: ["loans"]) = Rowshape::Table.new(name: "members", columns:, children:)

  def test_each_difference_of_the_declarations_is_a_line
    status = column("status", :string, listed: %w[active closed])
    ours = Rowshape::Table.new(
      name: "loans", columns: [column("renewals", :integer, min: 0, max: 3), column("note", :json), column("state", :string, listed: %w[out returned])],
      children: ["renewals"], parents: [Rowshape::Parent.new(name: "member", foreign_key: "member_id", foreign_type: nil, columns: [status])]
    )
    theirs = Rowshape::Table.new(
      name: "loans", columns: [column("renewals", :integer, min: 0, max: 5), column("note", :json, keys: true), column("state", :string, listed: %w[out returned lost]), column("due_on", :time)],
      children: ["reminders"], parents: [Rowshape::Parent.new(name: "member", foreign_key: "patron_id", foreign_type: nil, columns: [status, column("deleted_at", :time)])]
    )
    assert_equal [
      "loans.renewals max 3 in PROD, 5 in TEST",
      "loans.note keys false in PROD, true in TEST",
      "loans.state listed +lost only in TEST",
      "loans column due_on only in TEST",
      "loans children renewals only in PROD",
      "loans children reminders only in TEST",
      "loans.member foreign_key member_id in PROD, patron_id in TEST",
      "loans.member column deleted_at only in TEST"
    ], Rowshape::Comparison.differences(census(ours), census(theirs))
    assert_empty Rowshape::Comparison.differences(census(ours), census(ours))
  end

  # A table read through a model the scan made has no rule; one with no
  # rows tells nothing.
  def test_a_rule_only_one_side_ran_is_a_line_where_both_hold_shapes
    table = members(column("name", :string), children: [])
    ruled = census(table, shape(["name", "len 1 [ascii]"], %w[rule ok]))
    bare = census(table, shape(["name", "len 1 [ascii]"]))
    assert_equal ["members rule only in PROD"], Rowshape::Comparison.differences(ruled, bare)
    assert_equal ["members rule only in TEST"], Rowshape::Comparison.differences(bare, ruled)
    assert_empty Rowshape::Comparison.differences(ruled, census(table))
  end

  def test_a_class_is_compared_only_where_it_means_the_same_values
    comparable = ->(ours, theirs, klass) { Rowshape::Kinds.comparable?(ours, theirs, klass) }
    fines, more = column("fines", :integer, min: 0, max: 5000), column("fines", :integer, min: 0, max: 9000)
    assert_equal [true, true, false, false], ["nil", "not integer", "max", "in"].map { comparable.(fines, more, _1) }
    name, longer = column("name", :string, max_length: 20), column("name", :string, max_length: 40)
    assert_equal [true, true, false], ["empty", "not utf-8", "len 2+ [ascii]"].map { comparable.(name, longer, _1) }
    plan, gold = column("plan", :string, listed: %w[basic plus]), column("plan", :string, listed: %w[plus basic gold])
    assert_equal [true, false], ["=basic", "not listed"].map { comparable.(plan, gold, _1) }
    refute comparable.(gold, plan, "=gold")
    assert comparable.(plan, column("plan", :string, listed: %w[plus basic]), "not listed")
    plain, keyed = column("prefs", :json), column("prefs", :json, keys: true)
    assert_equal [true, true, false], ["string", "array 1", "object 1"].map { comparable.(plain, keyed, _1) }
    # Another kind means another vocabulary of classes: only nil is shared.
    assert_equal [true, false], %w[nil set].map { comparable.(column("at", :time), column("at", :string), _1) }
    assert_equal [true, false], ["nil", "len 1 [ascii]"].map { comparable.(column("plan", :string), plan, _1) }
  end

  def test_repeating_and_reordering_listed_values_keeps_the_class_and_rule_comparable
    plan = column("plan", :string, listed: %w[basic plus])
    prod = census(members(plan, children: []), shape(["plan", "not listed"], %w[rule plan:inclusion]))
    tests = census(members(plan.with(listed: %w[plus basic plus]), children: []), shape(%w[plan =basic], %w[rule ok]))

    assert_empty Rowshape::Comparison.differences(prod, tests)
    gap = prod.gap(tests, comparable: Rowshape::Comparison.comparable(prod, tests))
    assert_equal ["plan not listed", "rule plan:inclusion"], gap.features.keys.map(&:to_s)
  end

  # The rule's errors come from the validations the declarations come
  # from, so an error on a column declared otherwise is not compared.
  def test_a_feature_only_one_side_can_hold_is_no_gap
    ours = members(column("plan", :string, listed: %w[basic plus]), column("fines", :integer, min: 0, max: 5000), column("name", :string))
    theirs = members(column("plan", :string, listed: %w[basic plus gold]), column("fines", :integer, min: 0, max: 9000), column("name", :string), column("nickname", :string))
    prod = census(ours,
      shape(%w[plan =basic], %w[fines in], ["name", "len 2+ [ascii]"], ["loans count", "1"], %w[rule ok]),
      shape(["plan", "not listed"], %w[fines >max], %w[name empty], ["loans count", "2+"], ["rule", "fines:less_than_or_equal_to,name:blank,plan:inclusion"]))
    tests = census(theirs, shape(%w[plan =gold], %w[fines max], ["name", "len 2+ [ascii]"], %w[nickname nil], ["loans count", "1"], %w[rule ok]))
    gap = prod.gap(tests, comparable: Rowshape::Comparison.comparable(prod, tests))
    assert_equal [
      "members feature loans count 2+ rows=1",
      "members feature name empty rows=1",
      "members feature plan =basic rows=1"
    ], gap.lines.grep_v(/ row /)
    assert_equal ["fines >max", "fines in", "loans count 2+", "name empty", "plan =basic", "plan not listed", "rule fines:less_than_or_equal_to,name:blank,plan:inclusion"],
      (prod - tests).features.keys.map(&:to_s)
  end

  # "ok" is every validation's verdict: where a bound both sides declare
  # moved, a row the older code refused is ok on the newer with no row
  # changed. A column only one side has moves no verdict of the other's
  # rows, so there "ok" is compared.
  def test_ok_is_not_compared_where_a_column_both_have_moved
    newer = members(column("fines", :integer, min: 0, max: 9000), column("deleted_at", :time), column("nickname", :string), children: [])
    prod = census(newer,
      shape(%w[fines max], %w[deleted_at set], %w[nickname nil], %w[rule ok]),
      shape(%w[fines in], %w[deleted_at nil], %w[nickname nil], %w[rule ok]))
    older = members(column("fines", :integer, min: 0, max: 5000), column("deleted_at", :time), children: [])
    refused = census(older,
      shape(%w[fines >max], %w[deleted_at set], %w[rule fines:less_than_or_equal_to]),
      shape(%w[fines in], %w[deleted_at nil], %w[rule ok]))
    assert_empty prod.gap(refused, comparable: Rowshape::Comparison.comparable(prod, refused)).lines
    same = members(column("fines", :integer, min: 0, max: 9000), column("deleted_at", :time), children: [])
    blank = census(same,
      shape(%w[fines max], %w[deleted_at set], %w[rule deleted_at:blank]),
      shape(%w[fines in], %w[deleted_at nil], %w[rule ok]))
    assert_equal ["members candidate pair deleted_at set + rule ok rows=1 echoes=1"],
      prod.gap(blank, comparable: Rowshape::Comparison.comparable(prod, blank)).lines.grep_v(/ row /)
  end

  # A census compared with itself as the code of another day declares it,
  # with columns dropped or declared otherwise, has no gap: each class
  # either means the same values on both sides, or is not compared. Each
  # change is a difference line.
  def test_a_census_against_itself_as_other_code_declares_it_has_no_gap_and_names_each_change
    Hegel.test(test_cases: 300) do |tc|
      columns = tc.draw(integers(min_value: 1, max_value: 5)).times.map { Draw.column(tc, "c#{_1}") }
      table = Rowshape::Table.new(name: "t", columns:)
      rule = tc.draw(booleans)
      shapes = tc.draw(integers(min_value: 1, max_value: 6)).times.map do
        features = Rowshape::Features::Columns.new(table).of(columns.to_h { [_1.name, Draw.raw(tc, _1)] })
        features += [feature("rule", tc.draw(sampled_from(["ok", *columns.map { "#{_1.name}:blank" }])))] if rule
        Rowshape::Shape.new(features:)
      end
      prod = Rowshape::Census.new(table:, counts: shapes.to_h { [_1, 1] })
      changes = columns.map { tc.draw(sampled_from(%i[keep drop redeclare])) }
      kept = columns.zip(changes).filter_map do |column, change|
        case change
        when :keep then column
        when :redeclare
          # Lists such as [""] and ["", ""] declare the same values. Force
          # a real change when the second draw only repeats or reorders them.
          drawn = Draw.column(tc, column.name)
          same = drawn.with(listed: column.listed) == column && drawn.listed&.to_set == column.listed&.to_set
          same ? column.with(max_length: 1 + column.max_length.to_i) : drawn
        end
      end
      other = table.with(columns: kept)
      names = Rowshape::Grammar.features(other).keys + ["rule"]
      tests = Rowshape::Census.new(table: other, counts: shapes.to_h { |shape| [Rowshape::Shape.new(features: shape.features.select { names.include?(_1.column) }), 1] })
      assert_empty prod.gap(tests, comparable: Rowshape::Comparison.comparable(prod, tests)).lines
      assert_operator Rowshape::Comparison.differences(prod, tests).size, :>=, changes.count { _1 != :keep }
    end
  end
end
