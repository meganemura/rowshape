# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # Two censuses of one table whose files two versions of the code wrote:
  # production scanned last month, and the tests scanned with today's
  # code, or two scans of production a month apart. Each names a feature
  # by the code that read it, so a class can mean other values on the
  # other side: "max" of a column whose bound moved from 5000 to 9000,
  # "not listed" of a column that lists one more value. A plain compare of
  # the classes made such a feature a gap where the tests made the very
  # rows it names, and made a column only one side has a gap on every row.
  #
  # So the differences of the declarations are named first, one line
  # each, and the classes are compared only where both sides mean the
  # same values by them (comparable). A feature that only one side has is
  # no gap: the other side could not have held it. Comparison reads the
  # two censuses alone.
  module Comparison
    PROD = "PROD" #: String
    TEST = "TEST" #: String
    # The attributes of a column that change what its classes mean, but
    # the list, which is named value by value.
    ATTRIBUTES = %i[kind min max max_length keys].freeze #: Array[Symbol]

    # Each way +theirs+, the census of the second file, declares the table
    # unlike +ours+, one line each, in the order the table declares its
    # columns, children, and parents: a column, a child count, or a parent
    # only one side has; an attribute of a column or a parent whose value
    # differs; a value only one side's list holds; and a rule only one
    # side ran, where both sides hold shapes.
    # @rbs ours: Census
    # @rbs theirs: Census
    # @rbs return: Array[String]
    def self.differences(ours, theirs)
      table, other = ours.table, theirs.table
      name = table.name
      lines = columns(name, table.columns, other.columns)
      lines += only("#{name} children", table.children, other.children)
      mine, yours = table.parents.to_h { [_1.name, _1] }, other.parents.to_h { [_1.name, _1] }
      lines += only("#{name} parent", mine.keys, yours.keys)
      mine.each do |key, parent|
        twin = yours[key] or next

        %i[foreign_key foreign_type].each do |attribute|
          held, given = parent.public_send(attribute), twin.public_send(attribute)
          lines << "#{name}.#{key} #{attribute} #{shown(held)} in #{PROD}, #{shown(given)} in #{TEST}" if held != given
        end
        lines += columns("#{name}.#{key}", parent.columns, twin.columns)
      end
      ruled, given = ruled(ours), ruled(theirs)
      lines << "#{name} rule only in #{ruled ? PROD : TEST}" if !ruled.nil? && !given.nil? && ruled != given
      lines
    end

    # Whether a feature of +ours+ means on +theirs+ the values it means
    # here: its column, order, child count, or parent is on both sides,
    # and its class names no bound, limit, list, or keys that moved
    # (Kinds.comparable?). A rule is compared where both sides ran one,
    # and a rule that names an error on a column declared otherwise, or
    # on a column only one side has, is not: the error came from the
    # validation that declaration came from. Nor is "ok" where a column
    # both sides have is declared otherwise.
    # @rbs ours: Census
    # @rbs theirs: Census
    # @rbs return: ^(Feature) -> bool
    def self.comparable(ours, theirs)
      table, other = ours.table, theirs.table
      checks = {} #: Hash[String, ^(String) -> bool]
      table.columns.each do |column|
        twin = other.column(column.name)
        checks[column.name] ||= ->(klass) { !twin.nil? && Kinds.comparable?(column, twin, klass) }
      end
      orders = other.orders
      table.orders.each_key { |order| checks[order] ||= ->(_) { orders.key?(order) } }
      table.children.each { |child| checks[Count.name(child)] ||= ->(_) { other.children.include?(child) } }
      table.parents.each do |parent|
        twin = other.parents.find { _1.name == parent.name }
        checks[parent.feature] ||= ->(_) { !twin.nil? }
        parent.columns.each do |column|
          state = twin&.columns&.find { _1.name == column.name }
          checks[parent.state(column)] ||= ->(klass) { !state.nil? && (klass == Parent::NONE || Kinds.comparable?(column, state, klass)) }
        end
      end
      # As in the difference lines, a list declares membership. Its order
      # and repeated values cannot change a validation's verdict.
      moved = table.columns.reject do |column|
        twin = other.column(column.name)
        twin && ATTRIBUTES.all? { column.public_send(_1) == twin.public_send(_1) } && column.listed&.to_set == twin.listed&.to_set
      end.map(&:name)
      rule = ruled(theirs) != false
      # "ok" names no column, but it is every validation's verdict: where a
      # column both sides declare moved, a row one side's code refused can
      # be ok on the other with no row changed. A column only one side has
      # does not move it, since the other side's rows never held a value
      # there to be judged.
      ok = moved.none? { other.column(_1) }
      checks[Feature::RULE] ||= ->(klass) { rule && (klass != Features::Rule::OK || ok) && errors(klass).none? { moved.include?(_1) } }
      lambda do |feature|
        check = checks.fetch(feature.column, nil)
        check.nil? || check.call(feature.klass)
      end
    end

    # The columns a rule's class names an error on.
    # @rbs klass: String
    # @rbs return: Array[String]
    def self.errors(klass)
      return [] if klass == Features::Rule::OK || klass.start_with?(Features::Rule::RAISED)

      klass.split(",").map { _1.rpartition(":").first }
    end

    # Whether the census's shapes hold the rule, or nil when it holds no
    # shape to tell by.
    # @rbs census: Census
    # @rbs return: bool?
    def self.ruled(census)
      shape = census.counts.keys.first or return
      census.table.column(Feature::RULE).nil? && shape.to_h.key?(Feature::RULE)
    end

    # @rbs prefix: String
    # @rbs ours: Array[Column]
    # @rbs theirs: Array[Column]
    # @rbs return: Array[String]
    def self.columns(prefix, ours, theirs)
      mine, yours = ours.to_h { [_1.name, _1] }, theirs.to_h { [_1.name, _1] }
      (mine.keys | yours.keys).flat_map do |name|
        column, twin = mine[name], yours[name]
        next ["#{prefix} column #{name} only in #{column ? PROD : TEST}"] unless column && twin

        where = "#{prefix}.#{name}"
        changed = ATTRIBUTES.filter_map do |attribute|
          held, given = column.public_send(attribute), twin.public_send(attribute)
          "#{where} #{attribute} #{shown(held)} in #{PROD}, #{shown(given)} in #{TEST}" if held != given
        end
        held, given = column.listed || [], twin.listed || []
        changed + (held - given).uniq.map { "#{where} listed +#{word(_1)} only in #{PROD}" } + (given - held).uniq.map { "#{where} listed +#{word(_1)} only in #{TEST}" }
      end
    end

    # @rbs what: String
    # @rbs ours: Array[String]
    # @rbs theirs: Array[String]
    # @rbs return: Array[String]
    def self.only(what, ours, theirs) = (ours - theirs).map { "#{what} #{_1} only in #{PROD}" } + (theirs - ours).map { "#{what} #{_1} only in #{TEST}" }

    # @rbs value: untyped
    # @rbs return: String
    def self.shown(value) = value.nil? ? "none" : value.to_s

    # A listed value as audit prints one: bare, or as JSON where a space or
    # a comma would blur where it ends.
    # @rbs value: String
    # @rbs return: String
    def self.word(value) = value.match?(Grammar::BARE) ? value : JSON.generate(value)
  end
end
