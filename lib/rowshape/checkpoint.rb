# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require "fileutils"

module Rowshape
  # Where a scan keeps its place, so a scan that stops goes on from it:
  # one file per table in a folder beside the shape file, which holds the
  # scan that kept it, the key of the last row read, the rows read, whether
  # the table is done, and the count of each set of classes so far. A file
  # is written whole under another name and renamed over the old one, so a
  # scan stopped at any moment, a kill included, leaves a place it reached
  # whole, and never half of one.
  #
  # It holds what a shape file does not: exact counts, and the key of the
  # last row read, which can be a value of a row, such as a code or an
  # email that is a key. So it stays beside the shape file, on the machine
  # that holds the copy, and the scan deletes it once it has written the
  # file. It holds no other value.
  class Checkpoint
    # A table's place: the key of the last row read, how many rows were
    # read, whether every row was, and the count of each set of classes.
    Place = Data.define(
      :last, #: Array[untyped]?
      :read, #: Integer
      :done, #: bool
      :counts #: Hash[Array[String], Integer]
    )

    # @rbs @made: bool
    # @rbs @kept: Hash[String, Float]
    # @rbs @every: Float
    # @rbs @clock: ^() -> Float

    attr_reader :path #: String

    # A place is kept at most once in +every+ seconds for each table, and
    # always when the table is done: a scan stopped between two places reads
    # again the rows after the earlier one, which costs less than keeping a
    # place after every batch (docs/decisions/0011-a-scan-keeps-its-place-beside-the-file.md).
    # @rbs path: String
    # @rbs every: Float
    # @rbs clock: ^() -> Float
    # @rbs return: void
    def initialize(path, every: 1.0, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      @path = path
      @every = every
      @clock = clock
      @made = false
      @kept = {}
    end

    # The place a scan of +scan+ left +table+ at, or nil when it kept none.
    # A place another scan kept is refused, by what differs: its counts are
    # of other classes, or of other rows.
    # @rbs table: String
    # @rbs scan: Hash[String, untyped]
    # @rbs return: Place?
    def place(table, scan)
      file = file(table)
      data = JSON.parse(::File.read(file, encoding: "UTF-8"))
      kept = data.fetch("scan")
      scan = plain(scan)
      unless kept == scan
        what = (scan.keys | kept.keys).find { scan[_1] != kept[_1] }
        raise Error, "#{file} is the place of a scan of other #{what}; delete #{path} to scan again"
      end
      counts = data.fetch("counts").to_h { |classes, count| [classes.map { String(_1) }, Integer(count)] }
      Place.new(last: data.fetch("last"), read: Integer(data.fetch("read")), done: data.fetch("done") == true, counts:)
    rescue Errno::ENOENT
      nil
    rescue JSON::ParserError, KeyError, TypeError, ArgumentError, NoMethodError => e
      raise Error, "#{file(table)} is no place a scan kept: #{e.message}"
    end

    # Keeps +place+ for +table+, unless a place of it was kept less than
    # every seconds ago and the table is not done.
    # @rbs table: String
    # @rbs scan: Hash[String, untyped]
    # @rbs place: Place
    # @rbs return: void
    def keep(table, scan, place)
      now = @clock.call
      kept = @kept[table]
      return if !place.done && kept && now - kept < @every

      @kept[table] = now
      FileUtils.mkdir_p(path) unless @made
      @made = true
      file = file(table)
      text = JSON.generate({scan: plain(scan), last: place.last, read: place.read, done: place.done, counts: place.counts.to_a})
      ::File.write("#{file}.tmp", text)
      ::File.rename("#{file}.tmp", file)
    end

    # @rbs return: bool
    def exist? = ::File.exist?(path)

    # @rbs return: void
    def clear = FileUtils.rm_rf(path)

    private

    # Each table's file is named by its name, with each byte that is not a
    # letter, a digit, _, ., or - written as %XX, so two names never share
    # a file and every name makes one.
    # @rbs table: String
    # @rbs return: String
    def file(table) = ::File.join(path, "#{table.b.gsub(/[^A-Za-z0-9_.-]/n) { format("%%%02X", _1.ord) }}.json")

    # +scan+ as JSON reads it back, so a scan compares equal to the one
    # read from a file.
    # @rbs scan: Hash[String, untyped]
    # @rbs return: Hash[String, untyped]
    def plain(scan) = JSON.parse(JSON.generate(scan))
  end
end
