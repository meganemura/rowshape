# frozen_string_literal: true

require "test_helper"

# A file of decided gaps: one gap line per decision, without its counts,
# then " # " and the reason. gaps leaves out what it decides, and names
# each line that is no longer a gap.
class DecidedTest < Minitest::Test
  # Of kind other, which builds 0 for any class, so a gap can build the
  # rows of the classes drawn below.
  TABLE = Rowshape::Table.new(name: "loans", columns: %w[a b c].map { Rowshape::Column.new(name: _1, kind: :other, min: nil, max: nil, max_length: nil, listed: nil, keys: false) })

  def draw_census(tc)
    rows = tc.draw(arrays(tuples(arrays(sampled_from(%w[x y z]), min_size: 3, max_size: 3), sampled_from(%w[ok a:blank]), integers(min_value: 1, max_value: 30)), min_size: 1, max_size: 12))
    Rowshape::Census.new(table: TABLE, counts: rows.to_h { |klasses, rule, count| [shape(*%w[a b c].zip(klasses), ["rule", rule]), count] })
  end

  def holds(shapes, item) = shapes.any? { |shape| (item - shape.features).empty? }

  def parse(text) = Rowshape::Decided.parse(text, "decided.txt")

  def test_each_line_is_a_gap_and_a_reason
    decided = parse(<<~TEXT)
      # The gaps of the library app, decided.

      members feature name empty # today's code must handle it: test/models/member_test.rb plants it
      loans feature borrowed_at <=> returned_at after # should not exist: reported as a data fix#{"  "}
    TEXT
    assert_equal [
      [3, "members feature name empty # today's code must handle it: test/models/member_test.rb plants it"],
      [4, "loans feature borrowed_at <=> returned_at after # should not exist: reported as a data fix"]
    ], decided.lines
  end

  def test_a_line_with_no_reason_and_a_gap_decided_twice_are_refused
    [
      ["members feature name empty\n", "decided.txt:1: no reason: write the gap, then \" # \" and why it is decided"],
      ["members feature name empty # \n", "decided.txt:1: no reason: write the gap, then \" # \" and why it is decided"],
      ["members feature name empty #chance\n", "decided.txt:1: no reason: write the gap, then \" # \" and why it is decided"],
      ["members feature name empty # chance\n\nmembers feature name empty # a data fix\n", "decided.txt:3: members feature name empty is decided on line 1 too"]
    ].each do |text, message|
      error = assert_raises(Rowshape::Error) { parse(text) }
      assert_equal message, error.message
    end
    assert_equal "no file nothing.txt", assert_raises(Rowshape::Error) { Rowshape::Decided.read("nothing.txt") }.message
  end

  # A listed value may hold " # ", so a line decides the longest gap it
  # starts with. A line whose table no file could read says nothing yet.
  def test_a_line_decides_the_longest_gap_it_starts_with_and_one_that_decides_none_is_stale
    decided = parse(<<~TEXT)
      members feature plan =a # b # chance: the seeds pick a plan at random
      members feature name empty # today's code must handle it
      members feature name len 2+ [ja] # chance
      items feature pages 0 # should not exist
    TEXT
    keys = ["members feature plan =a", "members feature plan =a # b", "members feature name empty", "members feature fines_cents >max"]
    chosen, stale = decided.judge(keys, unknown: ->(line) { line.start_with?("items ") })
    assert_equal ["members feature plan =a # b", "members feature name empty"], chosen.to_a
    assert_equal ["members feature name len 2+ [ja] # chance"], stale
  end

  # A line that names an echo decides the line gaps prints for it: the
  # same rows hold both, and a file written with --all, or before features
  # were grouped, names echoes.
  def test_a_line_that_names_an_echo_decides_the_line_it_echoes
    decided = parse("loans feature rule renewals:greater_than_or_equal_to # should not exist: reported as a data fix\n")
    keys = ["loans feature renewals <min"]
    echoes = {"loans feature rule renewals:greater_than_or_equal_to" => "loans feature renewals <min"}
    assert_equal [Set["loans feature renewals <min"], []], decided.judge(keys, echoes:)
    assert_equal [Set.new, ["loans feature rule renewals:greater_than_or_equal_to # should not exist: reported as a data fix"]], decided.judge(keys)
  end

  # The blunt tool: a table, or each line that reads a column, decided at
  # once. A difference of the code is no gap line, and a wildcard that
  # reaches no line is stale.
  def test_a_wildcard_decides_each_gap_line_of_its_table_or_its_column
    decided = parse(<<~TEXT)
      loans * # not tested now: the loans screen is being rewritten
      members.name * # not tested now: names come from the sign-up form
      members.nickname * # not tested now
      items * # chance
    TEXT
    reads = {
      "loans feature renewals <min" => ["loans.renewals"],
      "members feature name empty" => ["members.name"],
      "members candidate pair loans count 2+ + name len 2+ [ascii digit space]" => ["members.name"],
      "members feature plan not listed" => ["members.plan"]
    }
    keys = reads.keys + ["members column nickname only in TEST"]
    chosen, stale = decided.judge(keys, unknown: ->(line) { line.start_with?("items ") }, reads:)
    assert_equal ["loans feature renewals <min", "members feature name empty", "members candidate pair loans count 2+ + name len 2+ [ascii digit space]"], chosen.to_a
    assert_equal ["members.nickname * # not tested now"], stale
    assert_equal "decided.txt:2: loans * is decided on line 1 too", assert_raises(Rowshape::Error) { parse("loans * # a\nloans * # b\n") }.message
    assert_equal "decided.txt:1: no reason: write the gap, then \" # \" and why it is decided", assert_raises(Rowshape::Error) { parse("loans *\n") }.message
  end

  # A feature line stands for the features the same shapes hold that
  # read a column it reads, and every feature is a line or the echo of
  # one; --all gives each its line. The rows of a gap, which --summary
  # prints, hold every line of it.
  def test_a_feature_line_stands_for_features_of_its_rows_and_its_column
    reads = ->(feature) { feature.column == "rule" ? Rowshape::Features::Rule.errors(feature.klass).map { _1.split(":").first } : [feature.column] }
    Hegel.test(test_cases: 200) do |tc|
      ours = draw_census(tc)
      gap = ours - draw_census(tc)
      groups = gap.grouped_features(false)
      assert_equal gap.features.keys.sort_by(&:to_a), groups.flatten.sort_by(&:to_a)
      groups.each do |group|
        line = gap.singles(false).map(&:first).flatten.find { group.include?(_1) }
        assert_equal 1, group.map { ours.holding([_1]) }.uniq.size
        group.each { assert reads.(_1).intersect?(reads.(line)), "#{_1} echoes #{line}" unless _1 == line }
      end
      assert_equal gap.keys(all: true).grep(/ feature /).sort, (gap.keys + gap.echoes.keys).grep(/ feature /).sort
      assert_equal gap.features.size, gap.lines(all: true).grep(/ feature /).size
      # The rows of the gap hold each of its lines, and are rows of ours.
      assert_operator gap.rows, :<=, ours.rows
      (gap.features.values + gap.pairs.values).each { assert_operator _1, :<=, gap.rows }
      assert_equal 0, gap.rows if gap.empty?
    end
  end

  def test_a_line_pasted_with_its_counts_is_refused
    error = assert_raises(Rowshape::Error) { parse("loans candidate pair lost true + returned_at set rows=1 echoes=3 # chance\n").judge([]) }
    assert_equal "decided.txt:1: leave out rows= and echoes=, which move with every scan: loans candidate pair lost true + returned_at set rows=1 echoes=3 # chance", error.message
  end

  # The line of a pair stands for its echoes: deciding it leaves out the
  # group, where taking out the one pair would print the next as new.
  def test_a_decided_pair_takes_its_echoes_with_it
    table = Rowshape::Table.new(name: "loans", columns: [column("lost", :boolean), column("borrowed_at", :time), column("returned_at", :time)])
    on_time = [%w[borrowed_at set], %w[returned_at set], ["borrowed_at <=> returned_at", "before"]]
    theirs = Rowshape::Census.new(table:, counts: {
      shape(%w[lost false], *on_time) => 3,
      shape(%w[lost true], %w[borrowed_at set], %w[returned_at nil], ["borrowed_at <=> returned_at", "n/a"]) => 2
    })
    ours = Rowshape::Census.new(table:, counts: theirs.counts.merge(shape(%w[lost true], *on_time) => 1))
    gap = ours - theirs
    decided = Set["loans candidate pair lost true + returned_at set"]
    assert_equal ["loans candidate pair lost true + returned_at set"], gap.keys
    assert_empty gap.without(decided).lines
    assert_equal ["loans candidate pair borrowed_at <=> returned_at before + lost true rows=1"], gap.without(decided, all: true).lines.grep(/ candidate /)
    assert_equal 1, gap.without(decided, all: true).shapes.size
  end

  def test_a_gap_without_the_lines_decided_shows_the_rest_and_only_the_rest
    Hegel.test(test_cases: 300) do |tc|
      gap = draw_census(tc) - draw_census(tc)
      all = tc.draw(booleans)
      keys = gap.keys(all:)
      decided = keys.select { tc.draw(booleans) }.to_set
      left = gap.without(decided, all:)
      assert_equal keys - decided.to_a, left.keys(all:)
      assert_equal left.keys(all:), left.lines(all:).grep_v(/ row /).map { _1.sub(/ rows=\d+( echoes=\d+)?\z/, "") }
      (left.features.keys.map { [_1] } + left.pairs.keys).each { assert holds(left.shapes, _1), "#{_1.map(&:to_s)} not shown" }
      assert_equal gap, gap.without(Set.new, all:)
      assert_empty gap.without(keys.to_set, all:).lines(all:)
    end
  end
end
