# rbs_inline: enabled
# frozen_string_literal: true

require "json"

module Rowshape
  # The one thing that leaves the production copy: for each table, its
  # columns as the code declares them, the associations whose children it
  # counts, the belongs_to associations whose parents it reads with the
  # parents' state columns, and how many rows have each shape. A table
  # the scan sampled says so first, as "sample": N for 1 row in N, and a
  # table it read whole says nothing, so a file of whole tables is as it
  # was.
  # It holds no value of a row except the values a column's code lists.
  #
  # A table the scan could not read is in unread, with the class of the
  # error, and holds no columns and no shapes: counts of the rows read
  # before the error would read as the whole table. The error's message
  # stays out, because a database puts values of rows into its messages.
  #
  # scan is what the scan was told to read, which every table shares.
  ShapeFile = Data.define(
    :tables, #: Hash[String, Census]
    :unread, #: Hash[String, String]
    :scan #: Scan
  )

  # The switches a scan ran with, which its file names once: whether it ran
  # the rule, counted children, and read parents, and whether it wrote a
  # count of each shape, banded, or hid them all as 1. They are the
  # person's choices, not the code's, so two files of other switches are
  # not two states of one code: a merge of them would add counts of other
  # features, and gaps between them would name features one side never
  # read. Neither is done.
  Scan = Data.define(
    :rule, #: bool
    :children, #: bool
    :parents, #: bool
    :counts #: :banded | :hidden
  )

  class Scan
    # What a scan reads when it is told nothing.
    DEFAULT = new(rule: true, children: true, parents: true, counts: :banded) #: Scan

    # The first switch of +names+ whose value differs from +other+'s, with
    # both values, or nil when they agree.
    # @rbs other: Scan
    # @rbs names: Array[Symbol]
    # @rbs return: [String, String, String]?
    def difference(other, names = Scan.members)
      name = names.find { to_h.fetch(_1) != other.to_h.fetch(_1) } or return
      [name.to_s, to_h.fetch(name).to_s, other.to_h.fetch(name).to_s]
    end

    # @rbs return: bool
    def hidden? = counts == :hidden
  end

  class ShapeFile
    # @rbs tables: Hash[String, Census]
    # @rbs unread: Hash[String, String]
    # @rbs scan: Scan
    # @rbs return: void
    def initialize(tables:, unread: {}, scan: Scan::DEFAULT) = super

    VERSION = 6 #: Integer
    # A count under FLOOR is written as 1: a shape that few rows have can
    # point at one person.
    FLOOR = 5 #: Integer
    COUNTS = %i[banded hidden].freeze #: Array[:banded | :hidden]

    # A file that is not one names its path, as a command that reads two
    # files must.
    # @rbs path: String
    # @rbs return: ShapeFile
    def self.load(path)
      text = begin
        ::File.read(path, encoding: "UTF-8")
      rescue Errno::ENOENT
        raise Error, "no file #{path}"
      end
      begin
        parse(text)
      rescue Error => e
        raise Error, "#{path}: #{e.message}"
      end
    end

    # @rbs text: String
    # @rbs return: ShapeFile
    def self.parse(text)
      data = JSON.parse(text)
      raise Error, "not a rowshape file: version #{data["version"].inspect}, expected #{VERSION}" unless data.is_a?(Hash) && data["version"] == VERSION

      switches = data.fetch("scan")
      scan = Scan.new(
        rule: switches.fetch("rule") == true, children: switches.fetch("children") == true, parents: switches.fetch("parents") == true,
        counts: COUNTS.find { _1.to_s == switches.fetch("counts") } || raise(Error, "not a rowshape file: counts #{switches.fetch("counts")}")
      )
      entries = data.fetch("tables")
      unread = entries.select { |_, entry| entry.key?("error") }.to_h { |name, entry| [String(name), String(entry.fetch("error"))] }
      tables = entries.reject { |name, _| unread.key?(name) }.to_h do |name, entry|
        table = Table.new(
          name:, columns: entry.fetch("columns").map { column(_1) }, children: entry.fetch("children").map { String(_1) },
          parents: entry.fetch("parents").map { parent(_1) }
        )
        counts = entry.fetch("shapes").to_h do |shape|
          [Shape.new(features: shape.fetch("features").map { |column, klass| Feature.new(column: String(column), klass: String(klass)) }), Integer(shape.fetch("count"))]
        end
        [String(name), Census.new(table:, counts:, sample: entry["sample"]&.then { Integer(_1) })]
      end
      new(tables:, unread:, scan:)
    rescue JSON::ParserError, KeyError, TypeError, ArgumentError, NoMethodError => e
      raise Error, "not a rowshape file: #{e.message}"
    end

    # @rbs data: Hash[String, untyped]
    # @rbs return: Column
    def self.column(data)
      kind = data.fetch("kind").to_s.to_sym
      raise Error, "column #{data["name"]} has an unknown kind #{kind}" unless Kinds::ENTRIES.key?(kind)

      Column.new(
        name: String(data.fetch("name")), kind:, min: data.fetch("min"), max: data.fetch("max"),
        max_length: data.fetch("max_length"), listed: data.fetch("listed"), keys: data.fetch("keys") == true
      )
    end

    # @rbs data: Hash[String, untyped]
    # @rbs return: Parent
    def self.parent(data)
      type = data.fetch("foreign_type")
      Parent.new(
        name: String(data.fetch("name")), foreign_key: String(data.fetch("foreign_key")), foreign_type: type.nil? ? nil : String(type),
        columns: data.fetch("columns").map { column(_1) }
      )
    end

    # @rbs name: String
    # @rbs return: Census
    def table(name)
      tables.fetch(name) do
        raise Error, "#{name} was not read: #{unread.fetch(name)}" if unread.key?(name)

        raise Error, "no table #{name}; the file has #{tables.keys.sort.join(", ")}"
      end
    end

    # One column, parent, or shape per line, tables and shapes sorted, so
    # the diff of two files reads line by line. Hidden counts are written
    # as 1 here, as a count under FLOOR is, so a scan and a merge keep
    # their exact counts until the file is written.
    # @rbs return: String
    def to_json
      read = tables.map do |name, census|
        columns = census.table.columns.map { "        #{JSON.generate(_1.to_h)}" }
        shapes = census.counts.sort_by { |shape, _| shape.key }.map do |shape, count|
          "        #{JSON.generate({count: count < FLOOR || scan.hidden? ? 1 : count, features: shape.key})}"
        end
        children = JSON.generate(census.table.children)
        parents = census.table.parents.map { "        #{JSON.generate(_1.declared)}" }
        sample = "      \"sample\": #{census.sample},\n" if census.sample
        [name, "    #{JSON.generate(name)}: {\n#{sample}      \"columns\": #{list(columns, 6)},\n      \"children\": #{children},\n      \"parents\": #{list(parents, 6)},\n      \"shapes\": #{list(shapes, 6)}\n    }"]
      end
      failed = unread.map { |name, error| [name, "    #{JSON.generate(name)}: {\n      \"error\": #{JSON.generate(error)}\n    }"] }
      entries = (read + failed).sort_by(&:first).map(&:last)
      "{\n  \"version\": #{VERSION},\n  \"scan\": #{JSON.generate(scan.to_h)},\n  \"tables\": #{entries.empty? ? "{}" : "{\n#{entries.join(",\n")}\n  }"}\n}\n"
    end

    # @rbs path: String
    # @rbs return: void
    def write(path) = ::File.write(path, to_json)

    private

    # @rbs lines: Array[String]
    # @rbs indent: Integer
    # @rbs return: String
    def list(lines, indent) = lines.empty? ? "[]" : "[\n#{lines.join(",\n")}\n#{" " * indent}]"
  end
end
