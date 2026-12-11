# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require "time"
require_relative "rowshape/version"
require_relative "rowshape/column"
require_relative "rowshape/kinds"
require_relative "rowshape/order"
require_relative "rowshape/count"
require_relative "rowshape/shape"
require_relative "rowshape/census"
require_relative "rowshape/shape_file"
require_relative "rowshape/part"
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
  # children each row has, and the queries that count them. progress, when
  # given, is called with a table's name and the rows read from it so far:
  # with 0 as the table's scan begins, then after each batch.
  #
  # from and to bound the rows read by key, from included and to left
  # out, so a table read in ranges and merged gives the file of one scan.
  # sample reads 1 row in that many, chosen by key (Part), and the file
  # says so on each table. batch is the rows each query reads.
  #
  # A row is counted by its classes alone, and a shape is made once for
  # each set of classes, after the last row: a shape per row, hashed as a
  # list of features, was a tenth of a scan.
  # @rbs models: Array[untyped]
  # @rbs rule: bool
  # @rbs keys: Array[String]
  # @rbs children: bool
  # @rbs progress: (^(String, Integer) -> void)?
  # @rbs from: untyped
  # @rbs to: untyped
  # @rbs sample: Integer?
  # @rbs batch: Integer
  # @rbs return: ShapeFile
  def self.scan(models, rule: true, keys: [], children: true, progress: nil, from: nil, to: nil, sample: nil, batch: Source::ActiveRecord::BATCH)
    part = Part.new(from:, to:, sample:)
    tables = tables(models, keys:, children:).to_h do |model, table|
      functions = functions(table, rule:, count: Source::ActiveRecord.counter(model, table.children))
      names = functions.flat_map(&:names)
      counts = Hash.new(0) #: Hash[Array[String], Integer]
      read = 0
      progress&.call(table.name, read)
      Source::ActiveRecord.each_batch(model, records: rule, size: batch, part:) do |rows, _, size|
        unless rows.empty?
          results = functions.map { _1.classes(rows) }
          rows.each_index { |at| counts[results.flat_map { _1.fetch(at) }] += 1 }
        end
        progress&.call(table.name, read += size)
      end
      [table.name, Census.new(table:, counts: counts.to_h { |classes, count| [Shape.new(features: Features.named(names, classes)), count] }, sample:)]
    end
    ShapeFile.new(tables:)
  end

  # The table of each model. A name in keys that is no JSON column of
  # these tables is refused before any row is read: a misspelt name would
  # otherwise scan for hours and keep no key.
  # @rbs models: Array[untyped]
  # @rbs keys: Array[String]
  # @rbs children: bool
  # @rbs return: Hash[untyped, Table]
  def self.tables(models, keys: [], children: true)
    tables = models.to_h { [_1, Source::ActiveRecord.table(_1, keys:, children:)] }
    kept = tables.values.flat_map { |table| table.columns.select(&:keys).map { "#{table.name}.#{_1.name}" } }
    unknown = keys - kept
    raise Error, "no JSON column #{unknown.join(", ")} in #{tables.values.map(&:name).join(", ")}" unless unknown.empty?

    tables
  end

  # The feature functions of a table as one function of a batch of
  # records, which gives each record its features in the batch's order.
  # count counts the children of a batch, as Source::ActiveRecord.counter
  # does; a table that counts children needs it.
  # @rbs table: Table
  # @rbs rule: bool
  # @rbs count: (^(Array[Features::_Record]) -> Hash[String, Array[Integer]])?
  # @rbs return: ^(Array[Features::_Record]) -> Array[Array[Feature]]
  def self.features(table, rule: true, count: nil)
    functions = functions(table, rule:, count:)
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
  # @rbs return: Array[Features::_Function]
  def self.functions(table, rule: true, count: nil)
    raise Error, "#{table.name} has a column named rule, the name of the rule feature; scan it with rule: false" if rule && table.column(Feature::RULE)

    functions = [Features::Columns.new(table)] #: Array[Features::_Function]
    unless table.children.empty?
      raise Error, "#{table.name} counts #{table.children.join(", ")}, and no count was given to count them with" unless count

      functions << Features::Children.new(table, count)
    end
    functions << Features::Rule.new(table) if rule
    functions
  end

  # @rbs path: String
  # @rbs return: ShapeFile
  def self.load(path) = ShapeFile.load(path)

  # The shape files at +paths+, scans of parts of one copy (key ranges,
  # shards, tenants' databases), as one file in which the counts of each
  # table add up (Census#+). A table that two files describe differently
  # is refused with both files named: its shapes were read by other code.
  # @rbs paths: Array[String]
  # @rbs return: ShapeFile
  def self.merge(paths)
    first = {} #: Hash[String, String]
    tables = {} #: Hash[String, Census]
    paths.each do |path|
      file = begin
        load(path)
      rescue Errno::ENOENT
        raise Error, "no file #{path}"
      rescue Error => e
        raise Error, "#{path}: #{e.message}"
      end
      file.tables.each do |name, census|
        seen = tables[name]
        unless seen
          first[name] = path
          tables[name] = census
          next
        end
        what, ours, theirs = seen.difference(census)
        raise Error, "#{name} differs: #{what} #{ours} in #{first.fetch(name)}, #{theirs} in #{path}" if what

        tables[name] = seen + census
      end
    end
    ShapeFile.new(tables:)
  end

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
