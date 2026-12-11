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
  end
end
