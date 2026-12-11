# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # The gaps a team decided, from a text file the app's repository keeps:
  # one line per gap, as gaps prints it without rows= and echoes=, then
  # " # " and the reason. The counts move with every scan, and a decision
  # must not. A line names a feature or a pair by its classes, so the
  # file holds no value the shape file may not hold.
  #
  # The reason is required: the person who reads the file a year on must
  # know whether the row was set aside as chance or waits on a data fix.
  # Decided reads text alone; which lines are gaps now is the caller's.
  #
  # A line may also decide a whole table, "members * # reason", or every
  # line that reads one column of it, "members.nickname * # reason": the
  # blunt answer of a team that will not test that table or column now.
  # It decides the gap lines it reaches, and no difference of the code,
  # which says the code changed and is decided line by line.
  Decided = Data.define(
    :path, #: String
    :lines #: Array[[Integer, String]]
  )

  class Decided
    SEPARATOR = " # " #: String
    # The counts of a gap line, pasted with it.
    COUNTS = / (?:rows|echoes)=\d+\z/ #: Regexp
    # A line that decides a table, or a column of it: the table, then the
    # column or nil.
    WILDCARD = /\A([^ .]+)(?:\.([^ ]+))? \*\z/ #: Regexp

    # @rbs path: String
    # @rbs return: Decided
    def self.read(path)
      raise Error, "no file #{path}" unless File.file?(path)

      parse(File.read(path, encoding: "UTF-8"), path)
    end

    # Each line that is neither blank nor a comment, which starts with "#",
    # with its number. A line with no reason is refused, and so is a gap a
    # line above decided already: two reasons for one gap say two things.
    # @rbs text: String
    # @rbs path: String
    # @rbs return: Decided
    def self.parse(text, path)
      seen = {} #: Hash[String, Integer]
      lines = text.each_line.with_index(1).filter_map do |line, number|
        line = line.chomp.rstrip
        next if line.empty? || line.start_with?("#")

        gap, _, reason = line.partition(SEPARATOR)
        raise Error, "#{path}:#{number}: no reason: write the gap, then \"#{SEPARATOR}\" and why it is decided" if reason.strip.empty?

        first = seen[gap]
        raise Error, "#{path}:#{number}: #{gap} is decided on line #{first} too" if first

        seen[gap] = number
        [number, line] #: [Integer, String]
      end
      new(path:, lines:)
    end

    # The keys, of the lines gaps would print, that a line of the file
    # decides, and each line that decides none: the tests now make that
    # row, or the data no longer holds it, so the file must shrink. A line
    # decides the longest key it starts with, then the separator, so a
    # listed value that holds " # " is named whole, or the key whose line
    # it echoes, by +echoes+: the same rows hold both. A wildcard decides
    # each gap line of its table, or each whose own features read its column,
    # by +reads+, the "table.column" names of each gap line's columns; a
    # key +reads+ does not name, a difference of the code, is no gap line.
    # A line +unknown+ says is of a table whose gaps are not known, one a
    # file could not read, is neither: no one can say whether it is still a
    # gap.
    # @rbs keys: Array[String]
    # @rbs unknown: ^(String) -> bool
    # @rbs echoes: Hash[String, String]
    # @rbs reads: Hash[String, Array[String]]
    # @rbs return: [Set[String], Array[String]]
    def judge(keys, unknown: ->(_) { false }, echoes: {}, reads: {})
      decided = Set.new #: Set[String]
      stale = [] #: Array[String]
      lines.each do |number, line|
        gap = line.partition(SEPARATOR).first
        wildcard = gap.match(WILDCARD)
        key = (keys + echoes.keys).select { line.start_with?(_1 + SEPARATOR) }.max_by(&:size) unless wildcard
        reached = wildcard ? keys.select { reaches?(wildcard, _1, reads[_1]) } : [key && echoes.fetch(key, key)].compact
        if !reached.empty?
          decided.merge(reached)
        elsif gap.match?(COUNTS)
          raise Error, "#{path}:#{number}: leave out rows= and echoes=, which move with every scan: #{line}"
        elsif !unknown.call(line)
          stale << line
        end
      end
      [decided, stale]
    end

    private

    # Whether the line of +key+, which reads +columns+, is one a wildcard
    # decides: a gap line of its table, and of its column where it names
    # one.
    # @rbs wildcard: MatchData
    # @rbs key: String
    # @rbs columns: Array[String]?
    # @rbs return: bool
    def reaches?(wildcard, key, columns)
      table, column = wildcard[1], wildcard[2]
      return false unless columns && key.start_with?("#{table} ")

      column.nil? || columns.include?("#{table}.#{column}")
    end
  end
end
