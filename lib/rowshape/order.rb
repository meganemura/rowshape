# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # The order of two times in one row: the feature that reads two columns
  # at once, so the one that a column's own kind cannot build. Both
  # directions live here. features reads the order of each pair of a
  # table's times, and times builds the times of a shape so that every
  # order it names holds, with every choice at its least for the smallest
  # row and drawn for the hegeltest generator.
  module Order
    BEFORE = "before" #: String
    SAME = "same" #: String
    AFTER = "after" #: String
    # Either time is missing or reads as no time.
    NONE = "n/a" #: String
    CLASSES = [BEFORE, SAME, AFTER, NONE].freeze #: Array[String]

    DAY = 86_400 #: Integer
    # A step between two ranks is at least a day and a second. A date
    # column keeps only the day and a time-of-day column only the time, so
    # a step of a second alone, or of whole days alone, would put two
    # different ranks on one value once the row is written.
    DAYS = 366 #: Integer
    SECONDS = 59 #: Integer

    # @rbs first: String
    # @rbs second: String
    # @rbs return: String
    def self.name(first, second) = "#{first} <=> #{second}"

    # The order of each pair of the table's times in one stored row.
    # @rbs table: Table
    # @rbs raw: Hash[String, untyped]
    # @rbs return: Array[Feature]
    def self.features(table, raw)
      pairs = table.time_pairs
      at = pairs.flatten.uniq.to_h { [_1.name, Kinds::Moment.at(raw[_1.name])] }
      pairs.map { |first, second| Feature.new(column: name(first.name, second.name), klass: classify(at[first.name], at[second.name])) }
    end

    # @rbs first: ::Time?
    # @rbs second: ::Time?
    # @rbs return: String
    def self.classify(first, second)
      return NONE unless first && second

      case first <=> second
      when -1 then BEFORE
      when 0 then SAME
      else AFTER
      end
    end

    # The value of each time column the shape holds as set, one base time
    # plus a step per rank, so the row has every order the shape names.
    # The other time columns, nil or not time, are left to their kind.
    # @rbs table: Table
    # @rbs classes: Hash[String, String]
    # @rbs choose: Kinds::_Choices
    # @rbs return: Hash[String, ::Time]
    def self.times(table, classes, choose)
      ranks = ranks(table, classes)
      return {} if ranks.empty?

      base = Kinds::Moment.instant(choose)
      at = [base]
      ranks.values.max.to_i.times { at << at.fetch(-1) + choose.integer(1, DAYS) * DAY + choose.integer(1, SECONDS) }
      ranks.transform_values { at.fetch(_1) }
    end

    # The rank of each set time column: the length of the longest chain of
    # befores that ends at it, with same holding two columns on one rank.
    # The least ranks that keep every order are found by raising a rank
    # until each order holds. A rank can only reach the number of columns
    # when befores form a cycle, which no row can have.
    # @rbs table: Table
    # @rbs classes: Hash[String, String]
    # @rbs return: Hash[String, Integer]
    def self.ranks(table, classes)
      set = table.columns.filter_map { _1.name if _1.kind == :time && classes[_1.name] == Kinds::SET }
      steps = steps(table, classes, set)
      ranks = set.to_h { [_1, 0] }
      loop do
        raised = steps.select { |low, high, gap| ranks.fetch(high) < ranks.fetch(low) + gap }
        return ranks if raised.empty?

        raised.each { |low, high, gap| ranks[high] = [ranks.fetch(high), ranks.fetch(low) + gap].max }
        next if ranks.values.max.to_i < set.size

        orders = table.time_pairs.filter_map { |first, second| "#{name(first.name, second.name)} #{classes[name(first.name, second.name)]}" if set.include?(first.name) && set.include?(second.name) }
        raise Unsatisfiable, "#{table.name} has no row with #{orders.join(", ")}"
      end
    end

    # Each order the shape names as a step between two ranks: [low, high,
    # gap] says high's rank is at least gap above low's.
    # @rbs table: Table
    # @rbs classes: Hash[String, String]
    # @rbs set: Array[String]
    # @rbs return: Array[[String, String, Integer]]
    def self.steps(table, classes, set)
      steps = [] #: Array[[String, String, Integer]]
      table.time_pairs.each do |first, second|
        feature = name(first.name, second.name)
        klass = classes.fetch(feature, nil)
        next unless klass

        both = set.include?(first.name) && set.include?(second.name)
        raise Unsatisfiable, "#{table.name} has no row with #{feature} #{klass}, #{first.name} #{classes[first.name] || "missing"}, and #{second.name} #{classes[second.name] || "missing"}" if both == (klass == NONE)

        case klass
        when BEFORE then steps << [first.name, second.name, 1]
        when AFTER then steps << [second.name, first.name, 1]
        when SAME then steps << [first.name, second.name, 0] << [second.name, first.name, 0]
        when NONE then nil
        else raise Error, "#{table.name} has no order class #{klass} for #{feature}"
        end
      end
      steps
    end
  end
end
