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
  # read. Neither is done. columns is false in the file of rowshape
  # verdicts, whose shapes hold the rule alone.
  Scan = Data.define(
    :columns, #: bool
    :rule, #: bool
    :children, #: bool
    :parents, #: bool
    :counts #: :banded | :hidden
  )

  class Scan
    # What a scan reads when it is told nothing.
    DEFAULT = new(columns: true, rule: true, children: true, parents: true, counts: :banded) #: Scan

    # The switches of rowshape verdicts: the rule alone.
    VERDICTS = new(columns: false, rule: true, children: false, parents: false, counts: :banded) #: Scan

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

    VERSION = 8 #: Integer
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

    # Reads a file of this version, and refuses anything else in it: a
    # field the layout does not have, a value of another type, a count
    # the file would not write, and a class outside the grammar
    # (Grammar.check). The file is the one thing that leaves the copy, so
    # its reader is where its contract is kept: a file edited by hand, or
    # written by a scan with a bug, is refused before any command reads it.
    # @rbs text: String
    # @rbs return: ShapeFile
    def self.parse(text)
      data = JSON.parse(text)
      raise Error, "not a rowshape file: version #{data["version"].inspect}, expected #{VERSION}" unless data.is_a?(Hash) && data["version"] == VERSION

      fields(data, "the file", %w[version scan tables])
      switches = fields(data.fetch("scan"), "scan", %w[columns rule children parents counts])
      counts = COUNTS.find { _1.to_s == switches.fetch("counts") } ||
        raise(Error, "not a rowshape file: scan counts is #{JSON.generate(switches.fetch("counts"))}, not banded or hidden")
      scan = Scan.new(
        columns: flag(switches.fetch("columns"), "scan columns"), rule: flag(switches.fetch("rule"), "scan rule"),
        children: flag(switches.fetch("children"), "scan children"), parents: flag(switches.fetch("parents"), "scan parents"), counts:
      )
      entries = data.fetch("tables")
      raise Error, "not a rowshape file: tables is no object" unless entries.is_a?(Hash)

      unread = {} #: Hash[String, String]
      tables = {} #: Hash[String, Census]
      entries.each do |name, entry|
        if entry.is_a?(Hash) && entry.key?("error")
          error = fields(entry, "table #{name}", %w[error]).fetch("error")
          raise Error, "#{name} error #{JSON.generate(error)} names no exception class" unless error.is_a?(String) && error.match?(Grammar::CONSTANT)

          unread[name] = error
        else
          census = census(name, entry)
          Grammar.check(census, scan)
          tables[name] = census
        end
      end
      new(tables:, unread:, scan:)
    rescue JSON::ParserError => e
      raise Error, "not a rowshape file: #{e.message}"
    end

    # @rbs name: String
    # @rbs entry: untyped
    # @rbs return: Census
    def self.census(name, entry)
      where = "table #{name}"
      fields(entry, where, %w[columns children parents constraints shapes], %w[sample])
      table = Table.new(
        name:, columns: list(entry.fetch("columns"), "#{where} columns").map { column(_1, where) },
        children: list(entry.fetch("children"), "#{where} children").map { text(_1, "#{where} children") },
        parents: list(entry.fetch("parents"), "#{where} parents").map { parent(_1, where) }
      )
      counts = {} #: Hash[Shape, Integer]
      list(entry.fetch("shapes"), "#{where} shapes").each_with_index do |data, at|
        place = "#{where} shape #{at + 1}"
        fields(data, place, %w[count features])
        features = list(data.fetch("features"), "#{place} features").map do |pair|
          raise Error, "not a rowshape file: #{place} holds #{JSON.generate(pair)}, not a feature and its class" unless pair.is_a?(Array) && pair.size == 2 && pair.all?(String)

          Feature.new(column: pair.fetch(0), klass: pair.fetch(1))
        end
        shape = Shape.new(features:)
        raise Error, "not a rowshape file: #{place} is a shape #{name} holds before it" if counts.key?(shape)

        counts[shape] = positive(data.fetch("count"), "#{place} count")
      end
      constraints = list(entry.fetch("constraints"), "#{where} constraints").each_with_index.map { constraint(_1, "#{where} constraint #{_2 + 1}") }
      Census.new(table:, counts:, sample: entry.key?("sample") ? positive(entry.fetch("sample"), "#{where} sample") : nil, constraints:)
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Column
    def self.column(data, where)
      named = data.is_a?(Hash) && data["name"].is_a?(String) ? "#{where} column #{data["name"]}" : "#{where} column"
      fields(data, named, %w[name kind min max max_length listed keys])
      name = text(data.fetch("name"), "#{where} column name")
      place = "#{where} column #{name}"
      kind = Kinds::ENTRIES.keys.find { _1.to_s == data.fetch("kind") }
      raise Error, "not a rowshape file: #{place} has an unknown kind #{JSON.generate(data.fetch("kind"))}" unless kind

      listed = data.fetch("listed")
      raise Error, "not a rowshape file: #{place} listed is #{JSON.generate(listed)}, not a list of text" unless listed.nil? || (listed.is_a?(Array) && listed.all?(String))

      Column.new(
        name:, kind:, min: integer(data.fetch("min"), "#{place} min"), max: integer(data.fetch("max"), "#{place} max"),
        max_length: integer(data.fetch("max_length"), "#{place} max_length"), listed:, keys: flag(data.fetch("keys"), "#{place} keys")
      )
    end

    # A constraint is counted, with the rows that break it, or not, with
    # the reason. Its name's form and the reason are held to the grammar
    # with the table's census (Grammar.check).
    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Constraint
    def self.constraint(data, where)
      counted = data.is_a?(Hash) && data.key?("broken")
      fields(data, where, counted ? %w[constraint broken] : %w[constraint not_counted])
      name = text(data.fetch("constraint"), "#{where} name")
      return Constraint.new(name:, broken: count(data.fetch("broken"), "#{where} broken"), reason: nil) if counted

      Constraint.new(name:, broken: nil, reason: text(data.fetch("not_counted"), "#{where} not_counted"))
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Parent
    def self.parent(data, where)
      named = data.is_a?(Hash) && data["name"].is_a?(String) ? "#{where} parent #{data["name"]}" : "#{where} parent"
      fields(data, named, %w[name foreign_key foreign_type columns])
      name = text(data.fetch("name"), "#{where} parent name")
      place = "#{where} parent #{name}"
      type = data.fetch("foreign_type")
      Parent.new(
        name:, foreign_key: text(data.fetch("foreign_key"), "#{place} foreign_key"), foreign_type: type.nil? ? nil : text(type, "#{place} foreign_type"),
        columns: list(data.fetch("columns"), "#{place} columns").map { column(_1, place) }
      )
    end

    # +data+, an object of the +required+ fields, and of +optional+ ones.
    # A field no shape file has could hold any text, so it is refused.
    # @rbs data: untyped
    # @rbs where: String
    # @rbs required: Array[String]
    # @rbs optional: Array[String]
    # @rbs return: Hash[String, untyped]
    def self.fields(data, where, required, optional = [])
      raise Error, "not a rowshape file: #{where} is no object" unless data.is_a?(Hash)

      missing = required.find { !data.key?(_1) }
      raise Error, "not a rowshape file: #{where} has no #{missing}" if missing

      other = data.keys.find { !required.include?(_1) && !optional.include?(_1) }
      raise Error, "not a rowshape file: #{where} has a field #{JSON.generate(other)} that no shape file has" if other

      data
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Array[untyped]
    def self.list(data, where)
      data.is_a?(Array) ? data : raise(Error, "not a rowshape file: #{where} is no list")
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: String
    def self.text(data, where)
      data.is_a?(String) && !data.empty? ? data : raise(Error, "not a rowshape file: #{where} is #{JSON.generate(data)}, not a name")
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Integer?
    def self.integer(data, where)
      data.nil? || data.is_a?(Integer) ? data : raise(Error, "not a rowshape file: #{where} is #{JSON.generate(data)}, not an integer")
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Integer
    def self.positive(data, where)
      data.is_a?(Integer) && data.positive? ? data : raise(Error, "not a rowshape file: #{where} is #{JSON.generate(data)}, not a count")
    end

    # A number of rows, which can be none.
    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: Integer
    def self.count(data, where)
      data.is_a?(Integer) && !data.negative? ? data : raise(Error, "not a rowshape file: #{where} is #{JSON.generate(data)}, not a count")
    end

    # @rbs data: untyped
    # @rbs where: String
    # @rbs return: bool
    def self.flag(data, where)
      [true, false].include?(data) ? data : raise(Error, "not a rowshape file: #{where} is #{JSON.generate(data)}, not true or false")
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
          "        #{JSON.generate({count: band(count), features: shape.key})}"
        end
        children = JSON.generate(census.table.children)
        parents = census.table.parents.map { "        #{JSON.generate(_1.declared)}" }
        constraints = census.constraints.map { "        #{JSON.generate(written(_1))}" }
        sample = census.sample ? "      \"sample\": #{census.sample},\n" : ""
        [name, "    #{JSON.generate(name)}: {\n#{sample}      \"columns\": #{list(columns, 6)},\n      \"children\": #{children},\n      \"parents\": #{list(parents, 6)},\n      \"constraints\": #{list(constraints, 6)},\n      \"shapes\": #{list(shapes, 6)}\n    }"]
      end
      failed = unread.map { |name, error| [name, "    #{JSON.generate(name)}: {\n      \"error\": #{JSON.generate(error)}\n    }"] }
      entries = (read + failed).sort_by(&:first).map(&:last)
      "{\n  \"version\": #{VERSION},\n  \"scan\": #{JSON.generate(scan.to_h)},\n  \"tables\": #{entries.empty? ? "{}" : "{\n#{entries.join(",\n")}\n  }"}\n}\n"
    end

    # @rbs path: String
    # @rbs return: void
    def write(path) = ::File.write(path, to_json)

    # The count a file writes for +count+ rows: under FLOOR as 1, and
    # any as 1 when the scan hides its counts. No row is written as 0,
    # which says as little: no row breaks the constraint.
    # @rbs count: Integer
    # @rbs return: Integer
    def band(count) = count.positive? && (count < FLOOR || scan.hidden?) ? 1 : count

    private

    # @rbs constraint: Constraint
    # @rbs return: Hash[Symbol, untyped]
    def written(constraint)
      broken = constraint.broken
      broken ? {constraint: constraint.name, broken: band(broken)} : {constraint: constraint.name, not_counted: constraint.reason}
    end

    # @rbs lines: Array[String]
    # @rbs indent: Integer
    # @rbs return: String
    def list(lines, indent) = lines.empty? ? "[]" : "[\n#{lines.join(",\n")}\n#{" " * indent}]"
  end
end
