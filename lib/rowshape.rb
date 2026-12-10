# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require "time"
require_relative "rowshape/version"
require_relative "rowshape/column"
require_relative "rowshape/kinds"
require_relative "rowshape/order"
require_relative "rowshape/shape"
require_relative "rowshape/census"
require_relative "rowshape/shape_file"
require_relative "rowshape/features"
require_relative "rowshape/source/active_record"

# Reads the rows of a production copy into shapes, features that hold no
# value, and gives a test suite the few shapes that cover every pair of
# features: as the smallest row of each, as a hegeltest generator, and as
# the shapes production has that the tests do not make.
module Rowshape
  class Error < StandardError; end

  # A shape no row can have, such as times whose orders form a cycle. A
  # shape read from real rows is never one; a file edited by hand can be.
  class Unsatisfiable < Error; end

  # Reads each model's rows, inside the app that holds the copy, into a
  # shape file. Each row becomes its shape, and only the count of each
  # shape is kept. keys names the JSON columns, as "table.column", whose
  # object keys the shapes keep.
  # @rbs models: Array[untyped]
  # @rbs rule: bool
  # @rbs keys: Array[String]
  # @rbs return: ShapeFile
  def self.scan(models, rule: true, keys: [])
    tables = tables(models, keys:).to_h do |model, table|
      counts = Hash.new(0) #: Hash[Shape, Integer]
      Source::ActiveRecord.each_result(model, features(table, rule:)) { counts[Shape.new(features: _1[:key])] += 1 }
      [table.name, Census.new(table:, counts: counts.to_h)]
    end
    ShapeFile.new(tables:)
  end

  # The table of each model. A name in keys that is no JSON column of
  # these tables is refused before any row is read: a misspelt name would
  # otherwise scan for hours and keep no key.
  # @rbs models: Array[untyped]
  # @rbs keys: Array[String]
  # @rbs return: Hash[untyped, Table]
  def self.tables(models, keys: [])
    tables = models.to_h { [_1, Source::ActiveRecord.table(_1, keys:)] }
    kept = tables.values.flat_map { |table| table.columns.select(&:keys).map { "#{table.name}.#{_1.name}" } }
    unknown = keys - kept
    raise Error, "no JSON column #{unknown.join(", ")} in #{tables.values.map(&:name).join(", ")}" unless unknown.empty?

    tables
  end

  # The feature functions of a table as one function of a batch of
  # records, which gives each record its features in the batch's order.
  # @rbs table: Table
  # @rbs rule: bool
  # @rbs return: ^(Array[Features::_Record]) -> Array[Array[Feature]]
  def self.features(table, rule: true)
    raise Error, "#{table.name} has a column named rule, the name of the rule feature; scan it with rule: false" if rule && table.column(Feature::RULE)

    functions = [Features::Columns.new(table)] #: Array[Features::_Function]
    functions << Features::Rule.new(table) if rule
    lambda do |batch|
      results = functions.map { _1.call(batch) }
      batch.each_index.map { |at| results.flat_map { _1.fetch(at) } }
    end
  end

  # @rbs path: String
  # @rbs return: ShapeFile
  def self.load(path) = ShapeFile.load(path)

  # A row as one line of JSON. A time is written in ISO 8601, which a
  # database and Time.iso8601 both read back. JSON cannot hold a string
  # that is not UTF-8, so such a string is written as Ruby writes its bytes.
  # @rbs row: Hash[String, untyped]
  # @rbs return: String
  def self.json(row)
    JSON.generate(row.transform_values do |value|
      case value
      when ::Time then value.utc.iso8601
      when String then value.valid_encoding? ? value : value.inspect[1...-1]
      else value
      end
    end)
  end
end
