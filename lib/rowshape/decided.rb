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
  Decided = Data.define(
    :path, #: String
    :lines #: Array[[Integer, String]]
  )

  class Decided
    SEPARATOR = " # " #: String
    # The counts of a gap line, pasted with it.
    COUNTS = / (?:rows|echoes)=\d+\z/ #: Regexp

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
    # listed value that holds " # " is named whole. A line +unknown+ says
    # is of a table whose gaps are not known, one a file could not read,
    # is neither: no one can say whether it is still a gap.
    # @rbs keys: Array[String]
    # @rbs unknown: ^(String) -> bool
    # @rbs return: [Set[String], Array[String]]
    def judge(keys, unknown: ->(_) { false })
      decided = Set.new #: Set[String]
      stale = [] #: Array[String]
      lines.each do |number, line|
        key = keys.select { line.start_with?(_1 + SEPARATOR) }.max_by(&:size)
        if key
          decided << key
        elsif line.partition(SEPARATOR).first.match?(COUNTS)
          raise Error, "#{path}:#{number}: leave out rows= and echoes=, which move with every scan: #{line}"
        elsif !unknown.call(line)
          stale << line
        end
      end
      [decided, stale]
    end
  end
end
