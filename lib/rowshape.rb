# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require "time"
require_relative "rowshape/version"
require_relative "rowshape/column"
require_relative "rowshape/kinds"
require_relative "rowshape/order"
require_relative "rowshape/count"
require_relative "rowshape/parent"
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

  # Rowshape.plant was called where Rails says the environment is
  # production.
  class InProduction < Error; end

  # Reads each model's rows, inside the app that holds the copy, into a
  # shape file. Each row becomes its shape, and only the count of each
  # shape is kept. keys names the JSON columns, as "table.column", whose
  # object keys the shapes keep. children: false leaves out how many
  # children each row has, and the queries that count them. parents: false
  # leaves out what each row's parent through each belongs_to is, and the
  # queries that find them. parent_columns names the columns of a parent,
  # as "table.association.column", that the shapes hold besides its state
  # columns. progress, when given, is called with a table's name and the
  # rows read from it so far: with 0 as the table's scan begins, then
  # after each batch.
  #
  # A row is counted by its classes alone, and a shape is made once for
  # each set of classes, after the last row: a shape per row, hashed as a
  # list of features, was a tenth of a scan.
  # @rbs models: Array[untyped]
  # @rbs rule: bool
  # @rbs keys: Array[String]
  # @rbs children: bool
  # @rbs parents: bool
  # @rbs parent_columns: Array[String]
  # @rbs progress: (^(String, Integer) -> void)?
  # @rbs return: ShapeFile
  def self.scan(models, rule: true, keys: [], children: true, parents: true, parent_columns: [], progress: nil)
    tables = tables(models, keys:, children:, parents:, parent_columns:).to_h do |model, table|
      functions = functions(table, rule:, count: Source::ActiveRecord.counter(model, table.children), lookup: Source::ActiveRecord.lookup(model, table.parents))
      names = functions.flat_map(&:names)
      counts = Hash.new(0) #: Hash[Array[String], Integer]
      read = 0
      progress&.call(table.name, read)
      Source::ActiveRecord.each_batch(model, records: rule) do |batch|
        results = functions.map { _1.classes(batch) }
        batch.each_index { |at| counts[results.flat_map { _1.fetch(at) }] += 1 }
        progress&.call(table.name, read += batch.size)
      end
      [table.name, Census.new(table:, counts: counts.to_h { |classes, count| [Shape.new(features: Features.named(names, classes)), count] })]
    end
    ShapeFile.new(tables:)
  end

  # The table of each model. A name in keys that is no JSON column of
  # these tables, or one in parent_columns that is no column of a parent
  # they read, is refused before any row is read: a misspelt name would
  # otherwise scan for hours and keep nothing of it.
  # @rbs models: Array[untyped]
  # @rbs keys: Array[String]
  # @rbs children: bool
  # @rbs parents: bool
  # @rbs parent_columns: Array[String]
  # @rbs return: Hash[untyped, Table]
  def self.tables(models, keys: [], children: true, parents: true, parent_columns: [])
    tables = models.to_h { [_1, Source::ActiveRecord.table(_1, keys:, children:, parents:, parent_columns:)] }
    names = tables.values.map(&:name).join(", ")
    kept = tables.values.flat_map { |table| table.columns.select(&:keys).map { "#{table.name}.#{_1.name}" } }
    unknown = keys - kept
    raise Error, "no JSON column #{unknown.join(", ")} in #{names}" unless unknown.empty?

    read = tables.values.flat_map { |table| table.parents.flat_map { |parent| parent.columns.map { "#{table.name}.#{parent.name}.#{_1.name}" } } }
    unknown = parent_columns - read
    raise Error, "no parent column #{unknown.join(", ")} in the parents of #{names}" unless unknown.empty?

    tables
  end

  # The feature functions of a table as one function of a batch of
  # records, which gives each record its features in the batch's order.
  # count counts the children of a batch, as Source::ActiveRecord.counter
  # does, and lookup finds the parents of a batch, as
  # Source::ActiveRecord.lookup does; a table that counts children or reads
  # parents needs the one it uses.
  # @rbs table: Table
  # @rbs rule: bool
  # @rbs count: (^(Array[Features::_Record]) -> Hash[String, Array[Integer]])?
  # @rbs lookup: (^(Array[Features::_Record]) -> Hash[String, Array[Parent::found]])?
  # @rbs return: ^(Array[Features::_Record]) -> Array[Array[Feature]]
  def self.features(table, rule: true, count: nil, lookup: nil)
    functions = functions(table, rule:, count:, lookup:)
    lambda do |batch|
      results = functions.map { _1.call(batch) }
      batch.each_index.map { |at| results.flat_map { _1.fetch(at) } }
    end
  end

  # The feature functions of a table, in the order a shape holds their
  # features.
  # @rbs table: Table
  # @rbs rule: bool
  # @rbs count: (^(Array[Features::_Record]) -> Hash[String, Array[Integer]])?
  # @rbs lookup: (^(Array[Features::_Record]) -> Hash[String, Array[Parent::found]])?
  # @rbs return: Array[Features::_Function]
  def self.functions(table, rule: true, count: nil, lookup: nil)
    raise Error, "#{table.name} has a column named rule, the name of the rule feature; scan it with rule: false" if rule && table.column(Feature::RULE)

    functions = [Features::Columns.new(table)] #: Array[Features::_Function]
    unless table.children.empty?
      raise Error, "#{table.name} counts #{table.children.join(", ")}, and no count was given to count them with" unless count

      functions << Features::Children.new(table, count)
    end
    unless table.parents.empty?
      raise Error, "#{table.name} reads the parents of #{table.parents.map(&:name).join(", ")}, and no lookup was given to find them with" unless lookup

      functions << Features::Parents.new(table, lookup)
    end
    functions << Features::Rule.new(table) if rule
    functions
  end

  # @rbs path: String
  # @rbs return: ShapeFile
  def self.load(path) = ShapeFile.load(path)

  # Writes +row+, a row of a shape (Census#row, a row line of gaps or rows,
  # or a draw of Rowshape::Hegel.rows), into +model+'s table exactly as
  # given, as an older version of the code could have left it, and gives
  # the record read back. It is the one method of rowshape that writes, and
  # it refuses to run in production.
  # @rbs model: untyped
  # @rbs row: Hash[String, untyped]
  # @rbs return: untyped
  def self.plant(model, row) = Source::ActiveRecord.plant(model, row)

  # A row as one line of JSON. A time is written in ISO 8601, which a
  # database and Time.iso8601 both read back. JSON cannot hold a string
  # that is not UTF-8, so such a string is written as Ruby writes its bytes.
  # The values of a parent are a Hash inside the row's, so it goes in too.
  # @rbs row: Hash[String, untyped]
  # @rbs return: String
  def self.json(row) = JSON.generate(plain(row))

  # @rbs value: untyped
  # @rbs return: untyped
  def self.plain(value)
    case value
    when ::Hash then value.transform_values { plain(_1) }
    when ::Time then value.utc.iso8601
    when String then value.valid_encoding? ? value : value.inspect[1...-1]
    else value
    end
  end
end
