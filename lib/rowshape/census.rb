# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # How many rows of one table have each shape, and the questions a test
  # suite asks of it. Every query is pure and reads only the counts, so a
  # census read back from a shape file answers the same as the scan did.
  # sample is N when the scan read 1 row in N (Part), and nil when it read
  # every row. constraints are the rules a row can break that its shape
  # does not hold, sorted by name, each with the rows that break it:
  # rowshape verdicts counts them, and a scan holds none.
  Census = Data.define(
    :table, #: Table
    :counts, #: Hash[Shape, Integer]
    :sample, #: Integer?
    :constraints #: Array[Constraint]
  )

  class Census
    # @rbs @kept: Hash[Symbol, Array[Shape]]
    # @rbs @holders: Hash[Array[Feature], Array[Shape]]
    # @rbs @rows: Hash[Array[Feature], Integer]

    # A census never changes, so what it works out once, such as its
    # cover and the shapes that hold each feature and pair, it keeps. Data
    # freezes the census when it is made, so the places to keep them in
    # are made first.
    # @rbs table: Table
    # @rbs counts: Hash[Shape, Integer]
    # @rbs sample: Integer?
    # @rbs constraints: Array[Constraint]
    # @rbs return: void
    def initialize(table:, counts:, sample: nil, constraints: [])
      @kept = {}
      @holders = {}
      @rows = {}
      super
    end

    # @rbs table: Table
    # @rbs shapes: Enumerable[Shape]
    # @rbs return: Census
    def self.count(table, shapes)
      counts = Hash.new(0) #: Hash[Shape, Integer]
      shapes.each { counts[_1] += 1 }
      new(table:, counts:, sample: nil, constraints: [])
    end

    # @rbs table: Table
    # @rbs return: Census
    def self.empty(table) = new(table:, counts: {}, sample: nil, constraints: [])

    # @rbs return: Integer
    def rows = counts.values.sum

    # The rows that hold each feature.
    # @rbs return: Hash[Feature, Integer]
    def singles = held_rows.filter_map { |item, rows| [item.fetch(0), rows] if item.size == 1 }.to_h

    # The rows that hold each pair of features.
    # @rbs return: Hash[Array[Feature], Integer]
    def pairs = held_rows.select { |item, _| item.size == 2 }

    # Shapes that today's validations refuse.
    # @rbs return: Array[Shape]
    def rejected = counts.keys.reject(&:ok?).sort_by(&:key)

    # The fewest shapes, found greedily, that hold every observed feature
    # and every observed pair of features. Pairs, not whole rows: the number
    # of shapes grows with every column, and pairs keep the rows few. It is
    # worked out on the first ask and kept: a generator built inside a
    # property's body asks for it on every test case.
    # @rbs return: Array[Shape]
    def cover = @kept[:cover] ||= choose(holders.keys)

    # Pairs of features of no common column that no row holds, although
    # each is common enough that min_expected rows would hold both if the
    # two were independent. Each is a candidate invariant. An order reads
    # both its times, so it is never paired with either: an order with a
    # nil time is impossible by construction, not by the code. Each
    # feature of a parent reads the key that finds it, so neither is a
    # parent present with its key nil, nor a missing parent with a state.
    # @rbs min_expected: Numeric
    # @rbs return: Array[[Feature, Feature, Float]]
    def absent_pairs(min_expected: 5)
      seen = pairs
      single = singles
      total = rows.to_f
      reads = table.reads
      absent = [] #: Array[[Feature, Feature, Float]]
      single.keys.combination(2).each do |pair|
        ordered = pair.sort_by(&:to_a)
        first, second = ordered.fetch(0), ordered.fetch(1)
        next if reads.fetch(first.column, [first.column]).intersect?(reads.fetch(second.column, [second.column])) || seen.key?(ordered)

        expected = single.fetch(first) * single.fetch(second) / total
        absent << [first, second, expected.round(1).to_f] if expected >= min_expected
      end
      absent.sort_by { |entry| [-entry[2], entry[0].to_a, entry[1].to_a] }
    end

    # The absent pairs, one line per fact, in a stable order, for an agent
    # to read. Pairs whose two features the same two sets of shapes hold
    # are one fact: a lost loan is never returned, and each order of the
    # returned time echoes it. The line names the simplest pair and how many
    # others echo it; all: true gives every pair a line.
    # @rbs min_expected: Numeric
    # @rbs all: bool
    # @rbs return: Array[String]
    def absent_lines(min_expected: 5, all: false)
      groups = absent_pairs(min_expected:).group_by do |first, second, _|
        all ? [first, second] : [holding([first]), holding([second])].to_set
      end
      lines = groups.values.map do |group|
        pair = simplest(group.map { |first, second, _| [first, second] })
        [pair, group.fetch(0)[2], group.size - 1] #: [Array[Feature], Float, Integer]
      end
      lines.sort_by { |pair, expected, _| [-expected, pair.map(&:to_a)] }.map do |pair, expected, echoes|
        "#{table.name} never #{pair.join(" + ")} expected=#{expected}#{" echoes=#{echoes}" if echoes.positive?}"
      end
    end

    # The pair that says the most of pairs that echo one another: the one
    # of fewest orders, because an order with a nil time only echoes the
    # nil, then the first by its features.
    # @rbs pairs: Array[Array[Feature]]
    # @rbs return: Array[Feature]
    def simplest(pairs)
      orders = table.orders
      pairs.sort_by { |pair| [pair.count { orders.key?(_1.column) }, pair.map(&:to_a)] }.fetch(0)
    end

    # The row of a shape, built from the shape alone, with every value the
    # least of its class. No value of a real row goes in. The times are
    # built together, so that each order the shape names holds.
    # @rbs shape: Shape
    # @rbs choose: Kinds::_Choices
    # @rbs return: Hash[String, untyped]
    def row(shape, choose = Kinds::Least)
      times = Order.times(table, shape.to_h, choose)
      shape.features.each_with_object({}) do |feature, row| #$ Hash[String, untyped]
        column = table.column(feature.column)
        row[feature.column] = times.fetch(feature.column) { Kinds.build(column, feature.klass, choose) } if column
      end
    end

    # The class of each child count the shape holds, by association. A
    # count is no value of the row, so row leaves it out, and a test makes
    # that many children beside the row.
    # @rbs shape: Shape
    # @rbs return: Hash[String, String]
    def children(shape)
      classes = shape.to_h
      table.children.each_with_object({}) do |name, counts| #$ Hash[String, String]
        klass = classes[Count.name(name)]
        counts[name] = klass if klass
      end
    end

    # The parent of each belongs_to the shape holds, by association: the
    # value of each state column, the least of its class or drawn by
    # +choose+, or the class that says why the row has none (n/a, missing,
    # unknown type). A parent is no value of the row, so row leaves it
    # out, and a test plants the parent before the row.
    # @rbs shape: Shape
    # @rbs choose: Kinds::_Choices
    # @rbs return: Hash[String, Parent::found]
    def parents(shape, choose = Kinds::Least)
      classes = shape.to_h
      table.parents.each_with_object({}) do |parent, parents| #$ Hash[String, Parent::found]
        parents[parent.name] = parent.build(classes, choose) if classes.key?(parent.feature)
      end
    end

    # @rbs shapes: Array[Shape]
    # @rbs return: Hash[Shape, Hash[String, untyped]]
    def smallest_rows(shapes = cover) = shapes.to_h { [_1, row(_1)] }

    # The shapes that hold each feature and each pair, in the order of the
    # counts: each shape's features, then its pairs.
    # @rbs return: Hash[Array[Feature], Array[Shape]]
    def holders
      hold
      @holders
    end

    # The shapes that hold +item+, by identity: two items held by the same
    # shapes give the same list. A Shape hashes each of its features, so
    # a list of thousands of them as a key took seconds where these take
    # none; holders and counts hold the same Shape objects.
    # @rbs item: Array[Feature]
    # @rbs return: Array[Integer]
    def holding(item) = holders.fetch(item).map(&:__id__)

    # The census of the rows of both, as one scan of both counts them, for
    # one table read in parts: key ranges, shards, tenants' databases. A
    # count read back from a file is a lower bound (ShapeFile::FLOOR), so a
    # sum of them is one too. Tables that differ do not add up, and nor do
    # a sample and every row, or samples of other sizes. A constraint adds
    # up as a count does: each part counts the rows of its own that break
    # it, against the whole table.
    # @rbs other: Census
    # @rbs return: Census
    def +(other)
      if (mismatch = difference(other))
        what, ours, theirs = mismatch
        raise Error, "#{table.name} differs: #{what} #{ours} in one, #{theirs} in the other"
      end

      added = constraints.each_with_index.map { |constraint, at| constraint + other.constraints.fetch(at) }
      with(counts: counts.merge(other.counts) { |_, mine, yours| mine + yours }, constraints: added)
    end

    # The first thing that tells this census's table from +other+'s, as
    # what differs and the value of each, or nil when they are the same
    # table: the same columns, as the code declared them, the same counted
    # children, and the same parents, with the same state columns as their
    # own tables declared them. Two such censuses were read by two scans
    # that gave a row the same shape. Then the constraints: two files that
    # count other constraints were written by other code, or against
    # another schema.
    # @rbs other: Census
    # @rbs return: [String, String, String]?
    def difference(other)
      return ["sample", fraction(sample), fraction(other.sample)] if sample != other.sample

      columns = columns_difference("", table.columns, other.table.columns)
      return columns if columns
      return ["children", listed(table.children), listed(other.table.children)] if table.children != other.table.children

      ours, theirs = table.parents.to_h { [_1.name, _1] }, other.table.parents.to_h { [_1.name, _1] }
      return ["parents", listed(ours.keys), listed(theirs.keys)] if ours.keys != theirs.keys

      ours.each do |name, parent|
        mine, yours = parent.to_h.except(:columns), theirs.fetch(name).to_h.except(:columns)
        attribute, value = mine.find { |key, held| yours.fetch(key) != held }
        return ["parent #{name} #{attribute}", JSON.generate(value), JSON.generate(yours.fetch(attribute))] if attribute

        parent_columns = columns_difference("parent #{name} ", parent.columns, theirs.fetch(name).columns)
        return parent_columns if parent_columns
      end
      ours, theirs = constraints.map(&:name), other.constraints.map(&:name)
      return ["constraints", listed(ours), listed(theirs)] if ours != theirs

      nil
    end

    # What this census has and +other+ does not.
    # @rbs other: Census
    # @rbs return: Gap
    def -(other) = gap(other)

    # What this census has and +other+ does not, of the features
    # +comparable+ says other can hold: a feature it cannot, of a column
    # only this side has or a class whose bound moved (Comparison), is no
    # gap, and nor is a pair that holds one. The shapes that show the
    # gaps are this census's own, whole.
    # @rbs other: Census
    # @rbs comparable: ^(Feature) -> bool
    # @rbs return: Gap
    def gap(other, comparable: ->(_) { true })
      known = other.singles
      theirs = other.pairs
      features = singles.reject { |feature, _| known.key?(feature) || !comparable.call(feature) }
      pairs = self.pairs.reject { |pair, _| theirs.key?(pair) || pair.any? { !known.key?(_1) || !comparable.call(_1) } }
      shapes = choose(features.keys.map { [_1] } + pairs.keys)
      Gap.new(census: self, features: features.sort_by { _1.first.to_a }.to_h, pairs: pairs.sort_by { |pair, _| pair.map(&:to_a) }.to_h, shapes:)
    end

    # Greedy set cover of +targets+ by this census's shapes, for the cover
    # and for the shapes that show a gap. Targets that the same shapes hold
    # count once. An order with a nil time is n/a wherever the nil is, so
    # each pair of the nil has echoes, and a count of every echo would
    # choose a shape for its nil times rather than for the rows it adds.
    #
    # A shape that alone holds a target is in every cover, so those go
    # first, and the rest only fill what they leave. Counted once, the
    # targets of such a shape no longer outweigh the rest: on the seeded
    # database of one real app, a table's cover grew from 17 shapes to 20
    # when echoes counted once, and took 16 with these shapes first.
    #
    # A tie goes to the shape with more rows, then to the first by its
    # features, so one census always gives the same shapes in the same
    # order.
    # @rbs targets: Array[Array[Feature]]
    # @rbs return: Array[Shape]
    def choose(targets)
      holders = self.holders
      # A Shape hashes each of its features, and a large table's targets
      # are held by thousands of shapes, so the choice tells shapes apart
      # by identity: holders and counts hold the same objects.
      left = targets.uniq { holding(_1) }.to_set
      sole = left.filter_map { |target| holders.fetch(target).then { _1.fetch(0) if _1.size == 1 } }.to_set.compare_by_identity
      # Each shape with the targets it holds, and no shape that holds
      # none: a gap's few targets are held by few of a large table's
      # shapes, and the choice reads only what each holds of what is left.
      held = {} #: Hash[Shape, Set[Array[Feature]]]
      held.compare_by_identity
      left.each { |target| holders.fetch(target).each { (held[_1] ||= Set.new) << target } }
      rows = {} #: Hash[Shape, Integer]
      rows.compare_by_identity
      counts.each { |shape, count| rows[shape] = count }
      keys = {} #: Hash[Shape, Array[[String, String]]]
      keys.compare_by_identity
      held.each_key { keys[_1] = _1.key }
      chosen = [] #: Array[Shape]
      until left.empty?
        held.delete_if { |_, targets| targets.none? { left.include?(_1) } }
        best = held.keys.min_by { |shape| [sole.include?(shape) ? 0 : 1, -held.fetch(shape).count { left.include?(_1) }, -rows.fetch(shape), keys.fetch(shape)] } or break

        chosen << best
        sole.delete(best)
        left -= held.delete(best).to_a
      end
      chosen
    end

    private

    # The first thing that tells +ours+ from +theirs+, columns of a table
    # or of a parent, which +prefix+ names, as difference gives it.
    # @rbs prefix: String
    # @rbs ours: Array[Column]
    # @rbs theirs: Array[Column]
    # @rbs return: [String, String, String]?
    def columns_difference(prefix, ours, theirs)
      ours, theirs = ours.to_h { [_1.name, _1.to_h] }, theirs.to_h { [_1.name, _1.to_h] }
      return ["#{prefix}columns", listed(ours.keys), listed(theirs.keys)] if ours.keys != theirs.keys

      ours.each do |name, column|
        attribute, value = column.find { |key, held| theirs.fetch(name).fetch(key) != held }
        return ["#{prefix}column #{name} #{attribute}", JSON.generate(value), JSON.generate(theirs.fetch(name).fetch(attribute))] if attribute
      end
      nil
    end

    # @rbs names: Array[String]
    # @rbs return: String
    def listed(names) = names.empty? ? "none" : names.join(", ")

    # @rbs sample: Integer?
    # @rbs return: String
    def fraction(sample) = sample ? "1/#{sample}" : "none"

    # The rows that hold each feature and each pair, in holders' order.
    # @rbs return: Hash[Array[Feature], Integer]
    def held_rows
      hold
      @rows
    end

    # A pair's place among the numbers hold gives its items: above every
    # feature's.
    WIDE = 1 << 32 #: Integer

    # Works out, once, the shapes and the rows that hold each feature and
    # each pair, and keeps them: gaps asks for them for the gap, for each
    # set of shapes it chooses, and for its lines. A table of 13,000
    # shapes of 30 columns holds about six million pairs, and an Array of
    # two Features as a Hash's key took most of a minute to hash that
    # often, so each feature is numbered once, a pair is a number made of
    # its two, and only the items are built as Arrays.
    # @rbs return: void
    def hold
      return unless @holders.empty? && !counts.empty?

      number = {} #: Hash[Feature, Integer]
      numbered = [] #: Array[Feature]
      shapes = {} #: Hash[Integer, Array[Shape]]
      rows = Hash.new(0) #: Hash[Integer, Integer]
      counts.each do |shape, count|
        held = shape.features.map { |feature| number[feature] ||= numbered.push(feature).size - 1 }
        held.each { (shapes[_1] ||= []) << shape }
        held.each { rows[_1] += count }
        sorted = held.sort_by { numbered.fetch(_1).to_a }
        sorted.each_with_index do |first, at|
          sorted.drop(at + 1).each do |second|
            pair = (first + 1) * WIDE + second
            (shapes[pair] ||= []) << shape
            rows[pair] += count
          end
        end
      end
      shapes.each do |item, holding|
        key = item < WIDE ? [numbered.fetch(item)] : [numbered.fetch(item / WIDE - 1), numbered.fetch(item % WIDE)]
        @holders[key] = holding
        @rows[key] = rows.fetch(item)
      end
    end
  end

  # What one census has and another does not. A feature only here is
  # certain. A pair only here, of two features the other census has, is a
  # candidate: a column that differs on every run (a join code, a token)
  # makes pairs the other census lacks by chance. The shapes are the fewest
  # of this census that show all of them.
  Gap = Data.define(
    :census, #: Census
    :features, #: Hash[Feature, Integer]
    :pairs, #: Hash[Array[Feature], Integer]
    :shapes #: Array[Shape]
  )

  class Gap
    # @rbs return: bool
    def empty? = features.empty? && pairs.empty?

    # One fact per line, in a stable order, for an agent to read. The
    # features of one column that one set of rows holds are one line, and
    # so are the pairs that one set of rows holds, which names how many
    # others echo it: a time nil in old rows is nil in the same rows as each
    # order of the time, and the rule's error of a value is in the rows of
    # the value. all: true gives each feature and each pair a line.
    # counts: false leaves out rows=, for a census whose file hid its
    # counts.
    # @rbs all: bool
    # @rbs counts: bool
    # @rbs return: Array[String]
    def lines(all: false, counts: true)
      facts = (singles(all) + groups(all)).map do |item, count, echoed|
        line = key(item)
        line << " rows=#{count}" if counts
        line << " echoes=#{echoed}" if echoed.positive?
        line
      end
      facts + shapes.map do |shape|
        rule = shape.rule
        "#{census.table.name} row #{rule ? "rule=#{rule} " : ""}#{Rowshape.json(census.row(shape))}#{beside(shape)}"
      end
    end

    # Each line lines prints for a feature or a pair, without rows= and
    # echoes=: what a file of decided gaps names (Decided). The counts move
    # with every scan, and a decision must not.
    # @rbs all: bool
    # @rbs return: Array[String]
    def keys(all: false) = (singles(all) + groups(all)).map { key(_1.first) }

    # The line of each feature and pair that echoes another, by the line
    # lines prints for them, with all: false. A file of decided gaps that
    # names one decides the line it echoes: the same rows hold both, and
    # a file written before features were grouped, or with --all, names
    # lines that are echoes now.
    # @rbs all: bool
    # @rbs return: Hash[String, String]
    def echoes(all: false)
      return {} if all

      (grouped_features(false).map { |group| group.map { [_1] } } + grouped(false)).each_with_object({}) do |group, echoes| #$ Hash[String, String]
        shown = key(first(group))
        group.each { echoes[key(_1)] = shown unless key(_1) == shown }
      end
    end

    # The columns of the table, as "table.column", that the features each
    # line names read: a feature reads its own column, an order its two
    # times, a parent's features the keys that find the parent, and the
    # rule the attributes its errors name. A child count reads none. A file
    # of decided gaps decides a column's lines by them (Decided). The
    # echoes' columns are left out: an echo of another column is a gap of
    # the same rows that the line does not name, and a person who decides
    # a column is not tested now has not decided it.
    # @rbs all: bool
    # @rbs return: Hash[String, Array[String]]
    def reads(all: false)
      items = grouped_features(all).map { |group| group.map { [_1] } } + grouped(all)
      items.to_h do |group|
        shown = first(group)
        [key(shown), shown.flat_map { read(_1) }.uniq.sort.map { "#{census.table.name}.#{_1}" }]
      end
    end

    # The rows of the shapes that hold any feature or pair of the gap: a
    # lower bound, as each count of a file is.
    # @rbs return: Integer
    def rows
      holders = census.holders
      shapes = (features.keys.map { [_1] } + pairs.keys).flat_map { holders.fetch(_1) }.uniq(&:__id__)
      shapes.sum { census.counts.fetch(_1) }
    end

    # The gap without the lines +decided+ names, each a key, and with the
    # shapes chosen again to show what is left. A line stands for the
    # features or pairs that echo it, as it does where lines prints it, so
    # they go with it: else the next of them would take its place as a new
    # line. With all: true each is a line of its own.
    # @rbs decided: Set[String]
    # @rbs all: bool
    # @rbs return: Gap
    def without(decided, all: false)
      gone = grouped_features(all).select { |group| decided.include?(key(first(group.map { [_1] }))) }.flatten.to_set
      features = self.features.reject { |feature, _| gone.include?(feature) }
      gone = grouped(all).select { decided.include?(key(census.simplest(_1))) }.flatten(1).to_set
      pairs = self.pairs.reject { |pair, _| gone.include?(pair) }
      with(features:, pairs:, shapes: census.choose(features.keys.map { [_1] } + pairs.keys))
    end

    # The line of a feature, one item, or of a pair, two, with no count.
    # @rbs item: Array[Feature]
    # @rbs return: String
    def key(item) = "#{census.table.name} #{item.size == 1 ? "feature" : "candidate pair"} #{item.join(" + ")}"

    # The child counts and the parents that go beside a row, for a table
    # that counts children or reads parents.
    # @rbs shape: Shape
    # @rbs return: String
    def beside(shape)
      text = +""
      text << " children=#{JSON.generate(census.children(shape))}" unless census.table.children.empty?
      text << " parents=#{Rowshape.json(census.parents(shape))}" unless census.table.parents.empty?
      text
    end

    # The features grouped by the shapes that hold them, or each alone
    # when all, each group as its first feature, its rows, and the number
    # of other features in it.
    # @rbs all: bool
    # @rbs return: Array[[Array[Feature], Integer, Integer]]
    def singles(all)
      singles = grouped_features(all).map do |group|
        item = first(group.map { [_1] })
        [item, features.fetch(item.fetch(0)), group.size - 1] #: [Array[Feature], Integer, Integer]
      end
      singles.sort_by { |item, _, _| item.map(&:to_a) }
    end

    # The pairs grouped by the shapes that hold them, or each pair alone
    # when all, each group as its simplest pair, its rows, and the number
    # of other pairs in it.
    # @rbs all: bool
    # @rbs return: Array[[Array[Feature], Integer, Integer]]
    def groups(all)
      groups = grouped(all).map do |group|
        pair = census.simplest(group)
        [pair, pairs.fetch(pair), group.size - 1] #: [Array[Feature], Integer, Integer]
      end
      groups.sort_by { |pair, _, _| pair.map(&:to_a) }
    end

    # The features by the shapes that hold them and a column they read, or
    # each alone when all: the first feature of a set the same shapes hold,
    # with each other of the set that reads a column it reads, then the
    # first of the rest. Two features of other columns are two facts even
    # where the same rows hold both, as a fine over the bound and a plan no
    # longer listed in the one member older code left: a decision on one is
    # no decision on the other. A feature that reads no column, a child
    # count or a rule that raised, is a line of its own.
    # @rbs all: bool
    # @rbs return: Array[Array[Feature]]
    def grouped_features(all)
      return features.keys.map { [_1] } if all

      features.keys.group_by { census.holding([_1]) }.values.flat_map do |set|
        groups = [] #: Array[Array[Feature]]
        until set.empty?
          head = first(set.map { [_1] }).fetch(0)
          columns = read(head)
          group, set = set.partition { _1 == head || read(_1).intersect?(columns) }
          groups << group
        end
        groups
      end
    end

    # The pairs by the shapes that hold them, or each alone when all.
    # @rbs all: bool
    # @rbs return: Array[Array[Array[Feature]]]
    def grouped(all)
      pairs.keys.group_by { all ? _1 : census.holding(_1) }.values
    end

    private

    # The item that stands for a group: a pair as Census#simplest has it,
    # and a feature that says the most of the others: one of no order, as
    # a pair has fewest, and of a column before the rule, which only says
    # what today's code makes of the values the other lines name.
    # @rbs group: Array[Array[Feature]]
    # @rbs return: Array[Feature]
    def first(group)
      return census.simplest(group) unless group.fetch(0).size == 1

      orders = census.table.orders
      group.min_by do |item|
        feature = item.fetch(0)
        [orders.key?(feature.column) ? 1 : 0, feature.column == Feature::RULE ? 1 : 0, feature.to_a]
      end || group.fetch(0)
    end

    # The columns of the table one feature reads (reads).
    # @rbs feature: Feature
    # @rbs return: Array[String]
    def read(feature)
      table = census.table
      return Features::Rule.errors(feature.klass).filter_map { _1.split(":").first unless _1.start_with?(Features::Rule::RAISED) } if feature.column == Feature::RULE

      table.reads.fetch(feature.column) { table.column(feature.column) ? [feature.column] : [] }
    end
  end
end
