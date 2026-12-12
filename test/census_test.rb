# frozen_string_literal: true

require "test_helper"

class CensusTest < Minitest::Test
  # Of kind other, which builds 0 for any class, so a gap's lines can
  # build the rows of the classes drawn below.
  TABLE = Rowshape::Table.new(name: "loans", columns: %w[a b c].map { Rowshape::Column.new(name: _1, kind: :other, min: nil, max: nil, max_length: nil, listed: nil, keys: false) })

  # Shapes over three columns with few classes each, so pairs repeat
  # across shapes the way they do in a real table.
  def draw_census(tc)
    rows = tc.draw(arrays(tuples(arrays(sampled_from(%w[x y z]), min_size: 3, max_size: 3), sampled_from(%w[ok a:blank]), integers(min_value: 1, max_value: 30)), min_size: 1, max_size: 12))
    counts = rows.to_h { |klasses, rule, count| [shape(*%w[a b c].zip(klasses), ["rule", rule]), count] }
    Rowshape::Census.new(table: TABLE, counts:)
  end

  def holds(shapes, item) = shapes.any? { |shape| (item - shape.features).empty? }

  def test_the_cover_holds_every_feature_and_pair_with_no_more_shapes_than_the_census
    Hegel.test(test_cases: 300) do |tc|
      census = draw_census(tc)
      cover = census.cover
      assert_operator cover.size, :<=, census.counts.size
      assert_equal cover.uniq, cover
      assert_empty cover - census.counts.keys
      (census.singles.keys.map { [_1] } + census.pairs.keys).each { assert holds(cover, _1), "#{_1.map(&:to_s)} not covered" }
    end
  end

  def test_the_cover_does_not_depend_on_the_order_the_shapes_came_in
    Hegel.test(test_cases: 300) do |tc|
      census = draw_census(tc)
      shuffled = census.counts.to_a.shuffle(random: Random.new(tc.draw(integers(min_value: 0, max_value: 2**31)))).to_h
      assert_equal census.cover, Rowshape::Census.new(table: TABLE, counts: shuffled).cover
    end
  end

  def test_a_gap_shows_each_of_its_features_and_pairs_in_its_shapes
    Hegel.test(test_cases: 300) do |tc|
      ours, theirs = draw_census(tc), draw_census(tc)
      gap = ours - theirs
      assert_empty((ours - ours).lines)
      assert_empty gap.features.keys & theirs.singles.keys
      (gap.features.keys.map { [_1] } + gap.pairs.keys).each { assert holds(gap.shapes, _1), "#{_1.map(&:to_s)} not shown" }
      gap.pairs.each_key { |pair| assert pair.all? { theirs.singles.key?(_1) } }
      assert_equal gap.pairs.size, gap.lines.grep(/ candidate pair /).sum { 1 + _1[/ echoes=(\d+)\z/, 1].to_i }
      assert_equal gap.pairs.size, gap.lines(all: true).grep(/ candidate pair /).size
    end
  end

  # A column d that holds what a holds, the way an order with a nil time
  # is n/a wherever the nil is: each pair of a has an echo of d, held by
  # the same shapes.
  def mirror(census)
    table = Rowshape::Table.new(name: census.table.name, columns: census.table.columns + [column("d", :other)])
    Rowshape::Census.new(table:, counts: census.counts.transform_keys { Rowshape::Shape.new(features: _1.features + [feature("d", _1.to_h.fetch("a"))]) })
  end

  def unmirror(shapes) = shapes.map { |shape| Rowshape::Shape.new(features: shape.features.reject { _1.column == "d" }) }

  # A greedy cover that counts every echo is not this: shapes of x x x ok,
  # x y x ok, and y x x a:blank against one of x z x a:blank gave a gap
  # of 3 shapes, and of 2 once d echoed a.
  def test_echoes_add_no_shape_to_a_cover_and_no_line_to_a_gap
    candidates = ->(gap) { gap.lines.grep(/ candidate pair /).map { _1.sub(/ echoes=\d+\z/, "") } }
    Hegel.test(test_cases: 300) do |tc|
      ours, theirs = draw_census(tc), draw_census(tc)
      assert_equal ours.cover, unmirror(mirror(ours).cover)
      gap, echoed = ours - theirs, mirror(ours) - mirror(theirs)
      assert_equal gap.shapes, unmirror(echoed.shapes)
      assert_equal candidates.(gap), candidates.(echoed)
    end
  end

  # Four pairs that one lost and returned loan holds, three of them through
  # an order. The line names the pair that reads no order, though another
  # sorts first.
  def test_the_pairs_one_set_of_rows_holds_are_one_line
    table = Rowshape::Table.new(name: "loans", columns: [column("lost", :boolean), column("borrowed_at", :time), column("returned_at", :time)])
    on_time = [%w[borrowed_at set], %w[returned_at set], ["borrowed_at <=> returned_at", "before"]]
    theirs = Rowshape::Census.new(table:, counts: {
      shape(%w[lost false], *on_time) => 3,
      shape(%w[lost true], %w[borrowed_at set], %w[returned_at nil], ["borrowed_at <=> returned_at", "n/a"]) => 2
    })
    ours = Rowshape::Census.new(table:, counts: theirs.counts.merge(shape(%w[lost true], *on_time) => 1))
    gap = ours - theirs
    assert_equal ["loans candidate pair lost true + returned_at set rows=1 echoes=1"], gap.lines.grep(/ candidate /)
    assert_equal [
      "loans candidate pair borrowed_at <=> returned_at before + lost true rows=1",
      "loans candidate pair lost true + returned_at set rows=1"
    ], gap.lines(all: true).grep(/ candidate /)
  end

  def test_counting_an_empty_part_changes_no_count_or_gap_line
    table = Rowshape::Table.new(name: "notices", columns: [column("copies", :other)])
    present = shape(%w[copies set])
    empty = Rowshape::Census.count(table, [])
    assert_equal 0, empty.rows
    Hegel.test(test_cases: 30) do |tc|
      count = tc.draw(integers(min_value: 1, max_value: 100))
      census = Rowshape::Census.count(table, Array.new(count, present))
      assert_equal census, empty + census
      assert_equal census, census + empty
      gap = census - empty
      assert_equal ["notices feature copies set rows=#{count}", 'notices row {"copies":0}'], gap.lines
      assert_equal ["notices feature copies set", 'notices row {"copies":0}'], gap.lines(counts: false)
    end
  end

  def test_queries_on_a_small_census
    census = Rowshape::Census.new(table: TABLE, counts: {
      shape(%w[a x], %w[b x], %w[c x], %w[rule ok]) => 40,
      shape(%w[a y], %w[b y], %w[c x], %w[rule ok]) => 30,
      shape(%w[a y], %w[b y], %w[c y], %w[rule a:blank]) => 2
    })
    assert_equal 72, census.rows
    assert_equal [shape(%w[a y], %w[b y], %w[c y], %w[rule a:blank])], census.rejected
    assert_equal 3, census.cover.size
    # 40 rows of a x and 32 of b y in 72 rows: 40 * 32 / 72 = 17.8 together.
    assert_equal(
      [["a x", "b y", 17.8], ["a y", "b x", 17.8], ["c x", "rule a:blank", 1.9], ["c y", "rule ok", 1.9]],
      census.absent_pairs(min_expected: 1.5).map { |a, b, expected| [a.to_s, b.to_s, expected] }
    )
    # a x and b x hold the same 40 rows, and a y and b y the other 32, so
    # the first two pairs say one thing: a and b change together.
    assert_equal ["loans never a x + b y expected=17.8 echoes=1", "loans never c x + rule a:blank expected=1.9 echoes=1"], census.absent_lines(min_expected: 1.5)
    assert_equal 4, census.absent_lines(min_expected: 1.5, all: true).size
  end

  # A parent present with its key nil, a missing parent with a status,
  # and a status with no parent are impossible by construction, so absent
  # pairs no two features that read member_id. The ones left are about
  # lost: a closed member's loan is never lost.
  def test_absent_never_pairs_two_features_that_read_the_key_of_a_parent
    member = Rowshape::Parent.new(name: "member", foreign_key: "member_id", foreign_type: nil, columns: [column("status", :string, listed: %w[active closed])])
    table = Rowshape::Table.new(name: "loans", columns: [column("member_id", :reference), column("lost", :boolean)], parents: [member])
    census = Rowshape::Census.new(table:, counts: {
      shape(%w[member_id set], %w[lost false], ["member parent", "present"], %w[member.status =active]) => 40,
      shape(%w[member_id set], %w[lost true], ["member parent", "present"], %w[member.status =closed]) => 20,
      shape(%w[member_id nil], %w[lost false], ["member parent", "n/a"], %w[member.status n/a]) => 20,
      shape(%w[member_id set], %w[lost false], ["member parent", "missing"], %w[member.status n/a]) => 20
    })
    assert_equal [
      ["lost false", "member.status =closed", 16.0],
      ["lost true", "member.status =active", 8.0],
      ["lost true", "member.status n/a", 8.0],
      ["lost true", "member parent missing", 4.0],
      ["lost true", "member parent n/a", 4.0],
      ["lost true", "member_id nil", 4.0]
    ], census.absent_pairs(min_expected: 1).map { |a, b, expected| [a.to_s, b.to_s, expected] }
  end

  # A generator built inside a property asks for the cover on every test
  # case, and the census never changes, so the cover is worked out once.
  def test_a_census_works_out_its_cover_once
    census = Rowshape::Census.new(table: TABLE, counts: {shape(%w[a x], %w[b x]) => 3, shape(%w[a y], %w[b x]) => 1})
    assert_same census.cover, census.cover
    other = census.with(counts: {shape(%w[a x], %w[b y]) => 1})
    assert_equal [shape(%w[a x], %w[b y])], other.cover
  end
end
