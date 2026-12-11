# rbs_inline: enabled
# frozen_string_literal: true

require "json"

module Rowshape
  # The one thing that leaves the production copy: for each table, its
  # columns as the code declares them, the associations whose children it
  # counts, the belongs_to associations whose parents it reads with the
  # parents' state columns, and how many rows have each shape.
  # It holds no value of a row except the values a column's code lists.
  ShapeFile = Data.define(
    :tables #: Hash[String, Census]
  )

  class ShapeFile
    VERSION = 4 #: Integer
    # A count under FLOOR is written as 1: a shape that few rows have can
    # point at one person.
    FLOOR = 5 #: Integer

    # @rbs path: String
    # @rbs return: ShapeFile
    def self.load(path) = parse(::File.read(path, encoding: "UTF-8"))

    # @rbs text: String
    # @rbs return: ShapeFile
    def self.parse(text)
      data = JSON.parse(text)
      raise Error, "not a rowshape file: version #{data["version"].inspect}, expected #{VERSION}" unless data.is_a?(Hash) && data["version"] == VERSION

      tables = data.fetch("tables").to_h do |name, entry|
        table = Table.new(
          name:, columns: entry.fetch("columns").map { column(_1) }, children: entry.fetch("children").map { String(_1) },
          parents: entry.fetch("parents").map { parent(_1) }
        )
        counts = entry.fetch("shapes").to_h do |shape|
          [Shape.new(features: shape.fetch("features").map { |column, klass| Feature.new(column: String(column), klass: String(klass)) }), Integer(shape.fetch("count"))]
        end
        [String(name), Census.new(table:, counts:)]
      end
      new(tables:)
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
    def table(name) = tables.fetch(name) { raise Error, "no table #{name}; the file has #{tables.keys.sort.join(", ")}" }

    # One column, parent, or shape per line, tables and shapes sorted, so
    # the diff of two files reads line by line.
    # @rbs return: String
    def to_json
      entries = tables.sort.map do |name, census|
        columns = census.table.columns.map { "        #{JSON.generate(_1.to_h)}" }
        shapes = census.counts.sort_by { |shape, _| shape.key }.map do |shape, count|
          "        #{JSON.generate({count: count < FLOOR ? 1 : count, features: shape.key})}"
        end
        children = JSON.generate(census.table.children)
        parents = census.table.parents.map { "        #{JSON.generate({**_1.to_h, columns: _1.columns.map(&:to_h)})}" }
        "    #{JSON.generate(name)}: {\n      \"columns\": #{list(columns, 6)},\n      \"children\": #{children},\n      \"parents\": #{list(parents, 6)},\n      \"shapes\": #{list(shapes, 6)}\n    }"
      end
      "{\n  \"version\": #{VERSION},\n  \"tables\": #{entries.empty? ? "{}" : "{\n#{entries.join(",\n")}\n  }"}\n}\n"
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
