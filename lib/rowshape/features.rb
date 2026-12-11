# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # A feature function turns a batch of records into the features of each,
  # in the batch's order, and a row's shape is the features of every
  # function in order. A function takes the batch, not one record, so one
  # that reads other tables says so in its signature and asks once per
  # batch, never once per row. Columns and Rule read each record alone, and
  # Children and Parents read other tables; a further function (the
  # branches a method takes on the row) is one more object with the same
  # names and classes.
  #
  # A function names its features once and gives each record only their
  # classes, so the scan counts a shape by its classes, and builds the
  # features of a shape once, not once per row.
  module Features
    # @rbs!
    #   interface _Record
    #     def attributes_before_type_cast: () -> Hash[String, untyped]
    #     def valid?: () -> bool
    #     def errors: () -> untyped
    #   end
    #
    #   interface _Function
    #     def names: () -> Array[String]
    #     def classes: (Array[_Record] batch) -> Array[Array[String]]
    #     def call: (Array[_Record] batch) -> Array[Array[Feature]]
    #   end

    # The features that +names+ and +classes+, side by side, stand for.
    # @rbs names: Array[String]
    # @rbs classes: Array[String]
    # @rbs return: Array[Feature]
    def self.named(names, classes) = names.each_with_index.map { |name, at| Feature.new(column: name, klass: classes.fetch(at)) }

    # The class of each column's stored value, then the order of each pair
    # of times. It reads values as the driver handed them over, before
    # ActiveRecord cast them, so neither normalizes nor an enum rewrites
    # what the database holds.
    class Columns
      # @rbs @entries: Array[[String, Column, Kinds::_Entry, bool]]
      # @rbs @pairs: Array[[String, String]]

      attr_reader :names #: Array[String]

      # What a row's classes need of the table is worked out here once:
      # the entry of each column and the names of the pairs of times.
      # @rbs table: Table
      # @rbs return: void
      def initialize(table)
        @entries = table.columns.map { [_1.name, _1, Kinds.entry(_1), _1.kind == :time] }
        @pairs = table.time_pairs.map { |first, second| [first.name, second.name] }
        @names = table.columns.map(&:name) + @pairs.map { |first, second| Order.name(first, second) }
      end

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[String]]
      def classes(batch) = batch.map { classes_of(_1.attributes_before_type_cast) }

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch) = classes(batch).map { Features.named(names, _1) }

      # @rbs raw: Hash[String, untyped]
      # @rbs return: Array[Feature]
      def of(raw) = Features.named(names, classes_of(raw))

      # Each time is read once, for its class and for its orders: reading
      # times was half of a scan, and reading each twice was half of that.
      # @rbs raw: Hash[String, untyped]
      # @rbs return: Array[String]
      def classes_of(raw)
        times = {} #: Hash[String, ::Time?]
        classes = @entries.map do |name, column, entry, time|
          value = raw[name]
          if value.nil?
            Kinds::NIL
          elsif time
            Kinds::Moment.of(times[name] = Kinds::Moment.at(value))
          else
            entry.classify(column, value)
          end
        end
        @pairs.each { |first, second| classes << Order.classify(times[first], times[second]) }
        classes
      end
    end

    # How many children each record has through each association its table
    # counts. +count+ is the one part that queries: it counts the children
    # of the whole batch, one grouped query per association, and gives the
    # counts in the batch's order. It comes from the source, so this class
    # reads no database itself.
    class Children
      # @rbs @children: Array[String]
      # @rbs @count: ^(Array[_Record]) -> Hash[String, Array[Integer]]

      attr_reader :names #: Array[String]

      # @rbs table: Table
      # @rbs count: ^(Array[_Record]) -> Hash[String, Array[Integer]]
      # @rbs return: void
      def initialize(table, count)
        @children = table.children
        @names = @children.map { Count.name(_1) }
        @count = count
      end

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[String]]
      def classes(batch)
        counts = @count.call(batch)
        batch.each_index.map do |at|
          @children.map { |name| Count.classify(counts.fetch(name).fetch(at)) }
        end
      end

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch) = classes(batch).map { Features.named(names, _1) }
    end

    # What each record's parent through each belongs_to is: none, missing,
    # or present with the class of each of its state columns. +lookup+ is
    # the one part that queries: it finds the parents of the whole batch,
    # one query per association, and gives what it found in the batch's
    # order. It comes from the source, so this class reads no database
    # itself.
    class Parents
      # @rbs @parents: Array[Parent]
      # @rbs @lookup: ^(Array[_Record]) -> Hash[String, Array[Parent::found]]

      attr_reader :names #: Array[String]

      # @rbs table: Table
      # @rbs lookup: ^(Array[_Record]) -> Hash[String, Array[Parent::found]]
      # @rbs return: void
      def initialize(table, lookup)
        @parents = table.parents
        @names = @parents.flat_map(&:names)
        @lookup = lookup
      end

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[String]]
      def classes(batch)
        found = @lookup.call(batch)
        batch.each_index.map do |at|
          @parents.flat_map { |parent| parent.classify(found.fetch(parent.name).fetch(at)) }
        end
      end

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch) = classes(batch).map { Features.named(names, _1) }
    end

    # What today's validations say about the row itself: ok, or each
    # attribute:error on the row's own columns. An error that depends on
    # other rows (taken, a missing parent) is left out, because a shape is
    # about one row.
    #
    # An error's type is a Symbol the code names, or the message a
    # validator gave in its place: errors.add(:name, "#{name} is reserved")
    # makes the type that String, and the row's name would enter the file.
    # So a type that is no Symbol is invalid, as ActiveModel calls an error
    # added with no type.
    class Rule
      INVALID = "invalid" #: String
      OK = "ok" #: String
      RAISED = "raised " #: String

      NAMES = [Feature::RULE].freeze #: Array[String]

      # Whether +klass+ is a class verdict can give a row of +table+: ok,
      # raised and the name of an exception class, or the errors on the
      # table's own columns, sorted, each a column and an error type.
      # @rbs table: Table
      # @rbs klass: String
      # @rbs return: bool
      def self.admits?(table, klass)
        return true if klass == OK
        return klass.delete_prefix(RAISED).match?(Grammar::CONSTANT) if klass.start_with?(RAISED)

        names = table.columns.map(&:name)
        errors = klass.split(",", -1)
        !errors.empty? && errors == errors.uniq.sort && errors.all? do |error|
          column, _, type = error.rpartition(":")
          names.include?(column) && (type == INVALID || type.match?(Grammar::IDENTIFIER))
        end
      end

      # Each error of a verdict that is not ok: a raise is one, and a
      # verdict of errors is each of them, as "attribute:error". A change of
      # the rules that adds an error to a row moves the row from one
      # verdict to another, and leaves the count of each of its old errors
      # as it was.
      # @rbs verdict: String
      # @rbs return: Array[String]
      def self.errors(verdict)
        return [] if verdict == OK
        return [verdict] if verdict.start_with?(RAISED)

        verdict.split(",")
      end

      # @rbs @columns: Array[String]

      # @rbs table: Table
      # @rbs return: void
      def initialize(table)
        @columns = table.columns.map(&:name)
      end

      # @rbs return: Array[String]
      def names = NAMES

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[String]]
      def classes(batch) = batch.map { [verdict(_1)] }

      # @rbs batch: Array[_Record]
      # @rbs return: Array[Array[Feature]]
      def call(batch) = classes(batch).map { Features.named(names, _1) }

      private

      # A validator that raises on an old row is a shape too, and one
      # such row must not stop the scan of the rest.
      #
      # An error type is a word of the code, except where the code made it
      # from text: errors.add(:name, :"#{name} is taken") is a Symbol that
      # holds the row's value, so a type that is no identifier is invalid,
      # as a message is. A class made with Class.new has no name, and its
      # inspect holds an address, so it is named by its first named
      # ancestor.
      # @rbs record: _Record
      # @rbs return: String
      def verdict(record)
        return OK if record.valid?

        own = record.errors.filter_map do |error|
          type = error.type
          "#{error.attribute}:#{type.is_a?(Symbol) && type.match?(Grammar::IDENTIFIER) ? type : INVALID}" if type != :taken && @columns.include?(error.attribute.to_s)
        end
        own.empty? ? OK : own.uniq.sort.join(",")
      rescue StandardError => e
        "#{RAISED}#{Grammar.named(e.class)}"
      end
    end
  end
end
