# rbs_inline: enabled
# frozen_string_literal: true

require "json"

module Rowshape
  # The second question a copy answers: how many of its rows a change of
  # the rules turns wrong. rowshape verdicts writes, on each side of the
  # change, a shape file whose shapes hold the rule alone, beside the rows
  # each constraint breaks; compare reads two of them.
  module Verdicts
    # The key of each row whose verdict is not ok, one line of JSON each,
    # {"table":..,"id":..,"verdict":..}, in a file beside the verdicts.
    # A key can be a value of a row, such as a code or an email that is a
    # key, so the file stays on the machine that holds the copy, as the
    # checkpoint does: it is how a person finds the rows a count stands
    # for, and the counts leave without it.
    class RowsFile
      # @rbs @file: ::File

      attr_reader :path #: String

      # Opens +path+ and cuts it to +from+ bytes, the size it had when the
      # place a resumed scan goes on from was kept: the rows after it are
      # read again, and their keys written again.
      # @rbs path: String
      # @rbs from: Integer
      # @rbs return: void
      def initialize(path, from: 0)
        @path = path
        @file = ::File.open(path, ::File::RDWR | ::File::CREAT, encoding: "UTF-8")
        if from > @file.size
          @file.close
          raise Error, "#{path} is shorter than the place the scan kept; delete its checkpoint to scan again"
        end
        cut(from)
      end

      # @rbs table: String
      # @rbs id: untyped
      # @rbs verdict: String
      # @rbs return: void
      def write(table, id, verdict) = @file.puts(JSON.generate({table:, id: Rowshape.plain(id), verdict:}))

      # The bytes written, all of them on disk, so a place kept with it
      # never names keys a stop could lose.
      # @rbs return: Integer
      def size
        @file.flush
        @file.pos
      end

      # Takes the keys after +size+ bytes back, as for a table whose read
      # stopped on an error: the file names it unread, and a key of it
      # would stand for a count no file holds.
      # @rbs size: Integer
      # @rbs return: void
      def cut(size)
        @file.flush
        @file.truncate(size)
        @file.seek(size)
      end

      # @rbs return: void
      def close = @file.close
    end

    # What a file can tell of how many rows a target counts: at least min
    # and at most max, which is nil where the file hid its counts, or, for
    # a constraint no query counted, the reason. A count a file wrote as 1
    # is 1 to 4 where it bands its counts and 1 or more where it hides
    # them; a target the file does not name is 0.
    Value = Data.define(
      :min, #: Integer
      :max, #: Integer?
      :reason #: String?
    )

    class Value
      ZERO = new(min: 0, max: 0, reason: nil) #: Value

      # The value +written+, as +file+ writes a count, stands for.
      # @rbs written: Integer
      # @rbs file: ShapeFile
      # @rbs return: Value
      def self.written(written, file)
        return new(min: written, max: written, reason: nil) unless written == 1
        return new(min: 1, max: nil, reason: nil) if file.scan.hidden?

        new(min: 1, max: ShapeFile::FLOOR - 1, reason: nil)
      end

      # How compare prints it: 0, 7, 1-4, >0, or not counted (type).
      # @rbs return: String
      def to_s
        return "not counted (#{reason})" if reason

        top = max
        return ">#{min - 1}" if top.nil?

        min == top ? min.to_s : "#{min}-#{top}"
      end

      # The rows of two counts: from the sum of their least to the sum of
      # their most, with no most where either has none. A value not
      # counted has no rows to add, and is never added.
      # @rbs other: Value
      # @rbs return: Value
      def +(other)
        mine, theirs = max, other.max
        Value.new(min: min + other.min, max: mine && theirs && mine + theirs, reason: nil)
      end

      # Whether some count is both this value and +other+, a value a
      # person declared: a not counted value is only any's, which is a
      # value of every count and every reason.
      # @rbs other: Value
      # @rbs return: bool
      def meets?(other)
        return true if other.reason == ANY
        return false if reason || other.reason

        mine, theirs = max, other.max
        (mine.nil? || other.min <= mine) && (theirs.nil? || min <= theirs)
      end

      # Whether +other+, a value another file writes, can be the same count
      # as this one, or the same reason it was not counted.
      # @rbs other: Value
      # @rbs return: bool
      def same?(other)
        return reason == other.reason if reason || other.reason

        meets?(other)
      end

      # The reason of the value any, which a person declares for a target
      # whose numbers they do not hold to.
      ANY = "any" #: String
    end

    # A target whose value differs between two files: an error of a table's
    # rule or a verdict, the set of a row's errors, both observed as
    # x_row_invalid, or a constraint, observed as x_constraint_broken.
    Difference = Data.define(
      :target, #: String
      :observation, #: String
      :before, #: Value
      :after #: Value
    )

    class Difference
      # @rbs return: String
      def line = "#{target}: #{before} -> #{after}"

      # @rbs return: Hash[Symbol, untyped]
      def to_h = {target:, observation:, before: VALUE.call(before), after: VALUE.call(after)}

      VALUE = ->(value) { value.reason ? {not_counted: value.reason} : {min: value.min, max: value.max} } #: ^(Value) -> Hash[Symbol, untyped]
    end

    ROW_INVALID = "x_row_invalid" #: String
    CONSTRAINT_BROKEN = "x_constraint_broken" #: String

    # The value each target of +file+ holds, by target, with its
    # observation: each error of each table's rule, as "<table> error
    # <error>", each verdict but ok, the set of a row's errors, as "<table>
    # rule <verdict>", where +combinations+, and each constraint by its
    # name. A table the file could not read holds none.
    #
    # A verdict is every error of a row at once, so a change that adds an
    # error to rows that had one already moves them from one verdict to
    # another, and the count of their old error does not move. The errors
    # say what the change does; the verdicts, which rows meet what.
    #
    # An error's value is the sum of the values of the verdicts that hold
    # it, as the file writes them, so 1-4 and 7 make 8-11. The rows of one
    # error are not written in the file: beside the counts of the verdicts
    # that hold it, they would give the count of a verdict under the floor
    # by a subtraction, which the floor is there to keep out of the file.
    # The true count is inside the sum on each side, so an error whose
    # count a change leaves as it was is never a line.
    # @rbs file: ShapeFile
    # @rbs combinations: bool
    # @rbs return: Hash[String, [String, Value]]
    def self.values(file, combinations: true)
      values = {} #: Hash[String, [String, Value]]
      file.tables.each do |name, census|
        errors = {} #: Hash[String, Value]
        census.counts.each do |shape, count|
          verdict = shape.to_h[Feature::RULE]
          next if verdict.nil? || verdict == Features::Rule::OK

          value = Value.written(file.band(count), file)
          Features::Rule.errors(verdict).each { errors[_1] = errors.fetch(_1, Value::ZERO) + value }
          values["#{name} rule #{verdict}"] = [ROW_INVALID, value] if combinations
        end
        errors.each { |error, value| values["#{name} error #{error}"] = [ROW_INVALID, value] }
        census.constraints.each do |constraint|
          broken = constraint.broken
          value = broken ? Value.written(file.band(broken), file) : Value.new(min: 0, max: 0, reason: constraint.reason)
          values[constraint.name] = [CONSTRAINT_BROKEN, value]
        end
      end
      values
    end

    # Each target whose value +base+ and +head+, files of rowshape verdicts
    # on two versions of the code, cannot both be, in order of target: no
    # one count is both its value before and its value after, or one side
    # counted it and the other could not. Values are what the files write,
    # so a change inside the band of 1 to 4 does not show, and neither does
    # a count of 7 beside a count the other file hid, which can be 7 too.
    # Between files that write counts alike, that is a value written
    # otherwise. Files whose shapes hold more than the rule, or a table
    # sampled unlike, are refused: their counts are of other things. The
    # verdicts are compared where +combinations+, and the errors always.
    # @rbs base: ShapeFile
    # @rbs head: ShapeFile
    # @rbs base_path: String
    # @rbs head_path: String
    # @rbs combinations: bool
    # @rbs return: Array[Difference]
    def self.compare(base, head, base_path: "BASE", head_path: "HEAD", combinations: false)
      files = [[base_path, base], [head_path, head]] #: Array[[String, ShapeFile]]
      files.each do |path, file|
        raise Error, "#{path} is no file of rowshape verdicts: its scan read the columns" unless file.scan == Scan::VERDICTS.with(counts: file.scan.counts)
      end
      base.tables.each do |name, census|
        theirs = head.tables[name] or next
        raise Error, "#{name} sample differs: #{census.sample ? "1/#{census.sample}" : "none"} in #{base_path}, #{theirs.sample ? "1/#{theirs.sample}" : "none"} in #{head_path}" if census.sample != theirs.sample
      end
      before, after = values(base, combinations:), values(head, combinations:)
      (before.keys | after.keys).sort.filter_map do |target|
        observation, was = before[target] || [after.fetch(target).first, Value::ZERO]
        _, now = after[target] || [observation, Value::ZERO]
        Difference.new(target:, observation:, before: was, after: now) unless was.same?(now)
      end
    end

    # The differences a team declared it expects of a change, from a
    # Markdown table the change's description or its repository keeps:
    #
    #   | Target | Observation | Before | After |
    #   | --- | --- | --- | --- |
    #   | members.preferences not null | x_constraint_broken | 0 | >0 |
    #   | members error preferences:blank | x_row_invalid | 0 | >0 |
    #
    # Target is a target as compare prints it, in backticks or not: an
    # error, one line per rule a change adds or moves, or a verdict, which
    # compare prints with --combinations; a row
    # of another observation is another tool's and is left alone. Before
    # and After are a count, a range such as 1-4, >N, or any.
    Declared = Data.define(
      :path, #: String
      :rows #: Array[[Integer, String, String, Value, Value]]
    )

    class Declared
      HEADER = %w[target observation before after].freeze #: Array[String]

      # @rbs path: String
      # @rbs return: Declared
      def self.read(path)
        raise Error, "no file #{path}" unless ::File.file?(path)

        parse(::File.read(path, encoding: "UTF-8"), path)
      end

      # The rows of the first table whose header is HEADER, each with its
      # line's number. A target declared twice, a value that is none of
      # the forms, and a file with no such table are refused.
      # @rbs text: String
      # @rbs path: String
      # @rbs return: Declared
      def self.parse(text, path)
        lines = text.each_line.map(&:chomp)
        start = lines.index { cells(_1)&.map(&:downcase) == HEADER } or
          raise Error, "#{path}: no table with the header | Target | Observation | Before | After |"
        seen = {} #: Hash[String, Integer]
        rows = [] #: Array[[Integer, String, String, Value, Value]]
        entries = lines.each_with_index.drop(start + 2)
        entries.each do |line, at|
          number = at + 1
          row = cells(line) or break entries
          raise Error, "#{path}:#{number}: a row of 4 cells, not #{row.size}" unless row.size == 4

          target, observation, before, after = row.map { _1.delete_prefix("`").delete_suffix("`").strip }
          next unless target && observation && before && after
          next unless [ROW_INVALID, CONSTRAINT_BROKEN].include?(observation)

          first = seen[target]
          raise Error, "#{path}:#{number}: #{target} is declared on line #{first} too" if first

          seen[target] = number
          rows << [number, target, observation, value(before, path, number), value(after, path, number)]
        end
        new(path:, rows:)
      end

      # The cells of a Markdown table's line, or nil for a line of no table.
      # @rbs line: String
      # @rbs return: Array[String]?
      def self.cells(line)
        line = line.strip
        return unless line.start_with?("|") && line.end_with?("|") && line.size > 1

        line[1...-1].to_s.split("|", -1).map(&:strip)
      end

      # @rbs text: String
      # @rbs path: String
      # @rbs number: Integer
      # @rbs return: Value
      def self.value(text, path, number)
        case text
        when Value::ANY then Value.new(min: 0, max: nil, reason: Value::ANY)
        when /\A\d+\z/ then Value.new(min: Integer(text, 10), max: Integer(text, 10), reason: nil)
        when /\A(\d+)-(\d+)\z/ then Value.new(min: Integer(text.split("-").fetch(0), 10), max: Integer(text.split("-").fetch(1), 10), reason: nil)
        when /\A>(\d+)\z/ then Value.new(min: Integer(text.delete_prefix(">"), 10) + 1, max: nil, reason: nil)
        else raise Error, "#{path}:#{number}: #{text.inspect} is no count, range such as 1-4, >N, or any"
        end
      end

      # The targets it declares that +found+ holds, and each row whose
      # declaration the files' values do not meet, as a line. +found+ gives
      # each target's observation and values; a target it lacks is 0 on
      # both sides, since neither file names it.
      # @rbs found: Hash[String, [String, Value, Value]]
      # @rbs return: [Array[String], Array[String]]
      def judge(found)
        met = [] #: Array[String]
        unmet = [] #: Array[String]
        rows.each do |number, target, observation, before, after|
          kind, was, now = found[target] || [observation, Value::ZERO, Value::ZERO]
          raise Error, "#{path}:#{number}: #{target} is observed as #{kind}, not #{observation}" unless kind == observation

          if was.meets?(before) && now.meets?(after)
            met << target
          else
            unmet << "mismatch #{target}: #{was} -> #{now}, declared #{shown(before)} -> #{shown(after)}"
          end
        end
        [met, unmet]
      end

      private

      # @rbs value: Value
      # @rbs return: String
      def shown(value) = value.reason == Value::ANY ? Value::ANY : value.to_s
    end
  end
end
