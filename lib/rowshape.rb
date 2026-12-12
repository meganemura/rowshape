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
require_relative "rowshape/constraint"
require_relative "rowshape/census"
require_relative "rowshape/shape_file"
require_relative "rowshape/grammar"
require_relative "rowshape/comparison"
require_relative "rowshape/decided"
require_relative "rowshape/part"
require_relative "rowshape/checkpoint"
require_relative "rowshape/verdicts"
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
  # from and to bound the rows read by key, from included and to left
  # out, so a table read in ranges and merged gives the file of one scan.
  # sample reads 1 row in that many, chosen by key (Part), and the file
  # says so on each table. batch is the rows each query reads.
  #
  # tables names tables the code has no model of. Each is read through a
  # model the scan makes (Source::ActiveRecord.anonymous), as the database
  # declares its columns, with no rule and no children: no code declares
  # them. A table is read once, by the first model of it.
  #
  # failed, when given, is called with a table's name and the error that
  # stopped its read, and the scan goes on to the next table; the file
  # names the table as unread, with the error's class. Without it, the
  # error stops the scan. A scan of every table of a large copy runs for
  # hours, and one table the code cannot read is no reason to lose the
  # others. A refusal of the arguments, a key that is no JSON column or a
  # bound the key cannot read, stops the scan either way, before any row
  # is read.
  #
  # checkpoint, when given, keeps the place each table was read to, and a
  # scan given the same checkpoint goes on from that place: a table done
  # is not read again, and a table begun is read after the last key kept
  # (Checkpoint). pause is the seconds the scan waits after each batch, so
  # a scan of a replica leaves room for the queries of others.
  #
  # counts: :hidden writes every count as 1, so the file says which shapes
  # the copy holds and not how many rows hold each.
  #
  # except names what the person leaves out of the file: a table, a
  # column as "table.column", a child count or a parent as
  # "table.association", and a parent's state column as
  # "table.association.column". What is left out is in no shape, and its
  # name is not in the file; a feature that reads it is left out with it
  # (Source::ActiveRecord.table). A name that names nothing is refused
  # before any row is read: a misspelt name would leave the column in.
  #
  # columns: false leaves out the class of each column and the orders of
  # its times, so a shape holds the rule alone, as rowshape verdicts reads
  # it. The table still declares its columns: the rule names them.
  #
  # constraints, when given, plans the constraints of each table before
  # any row is read (Source::ActiveRecord.constraints), and the scan counts
  # them after the table's rows, with pause after each query. rows, when
  # given, takes the key of each row whose verdict is not ok
  # (Verdicts::RowsFile).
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
  # @rbs from: untyped
  # @rbs to: untyped
  # @rbs sample: Integer?
  # @rbs batch: Integer
  # @rbs tables: Array[String]
  # @rbs failed: (^(String, StandardError) -> void)?
  # @rbs checkpoint: Checkpoint?
  # @rbs pause: Float
  # @rbs counts: :banded | :hidden
  # @rbs except: Array[String]
  # @rbs columns: bool
  # @rbs constraints: (^(untyped, Part) -> Array[Constraint::Pending])?
  # @rbs rows: Verdicts::RowsFile?
  # @rbs return: ShapeFile
  def self.scan(models, rule: true, keys: [], children: true, parents: true, parent_columns: [], progress: nil, from: nil, to: nil, sample: nil,
    batch: Source::ActiveRecord::BATCH, tables: [], failed: nil, checkpoint: nil, pause: 0.0, counts: :banded, except: [], columns: true, constraints: nil, rows: nil)
    switches = Scan.new(columns:, rule:, children:, parents:, counts:)
    part = Part.new(from:, to:, sample:)
    plain = tables.map { Source::ActiveRecord.anonymous(_1) }
    report = failed || ->(_, error) { raise error }
    unread = {} #: Hash[String, String]
    note = lambda do |name, error|
      report.call(name, error)
      unread[name] = Grammar.named(error.class)
    end
    built = tables(models + plain, keys:, children:, parents:, parent_columns:, except:, failed: note)
    built.each_key { Source::ActiveRecord.key_bounds(_1, part) } if part.ranged?
    planned = {} #: Hash[String, Array[Constraint::Pending]]
    built.each do |model, table|
      planned[table.name] = constraints&.call(model, part) || []
    rescue StandardError => e
      note.call(table.name, e)
    end
    read = {} #: Hash[String, Census]
    built.each do |model, table|
      pending = planned[table.name] or next
      start = rows&.size
      begin
        read[table.name] = census(model, table, rule: rule && !plain.include?(model), part:, batch:, progress:, checkpoint:, pause:, counts:, columns:, constraints: pending, rows:)
      rescue StandardError => e
        # An error that stops the scan leaves the keys and the place as
        # they are, and a resumed scan cuts the keys after the place. A
        # table the scan goes on from is unread: its keys are taken back,
        # and so is its place, which counted them.
        note.call(table.name, e)
        if rows && start
          rows.cut(start)
          checkpoint&.forget(table.name)
        end
      end
    end
    ShapeFile.new(tables: read, unread:, scan: switches)
  end

  # The census of +model+'s rows of +part+, from the place checkpoint kept
  # of it, if any. The place is kept after the progress is said, so a stop
  # that the progress raises leaves the place of the batch before, and the
  # batch it stopped at is read again.
  # @rbs model: untyped
  # @rbs table: Table
  # @rbs rule: bool
  # @rbs part: Part
  # @rbs batch: Integer
  # @rbs progress: (^(String, Integer) -> void)?
  # @rbs checkpoint: Checkpoint?
  # @rbs pause: Float
  # @rbs counts: :banded | :hidden
  # @rbs columns: bool
  # @rbs constraints: Array[Constraint::Pending]
  # @rbs rows: Verdicts::RowsFile?
  # @rbs return: Census
  def self.census(model, table, rule:, part:, batch:, progress:, checkpoint:, pause:, counts: :banded, columns: true, constraints: [], rows: nil)
    functions = functions(table, rule:, columns:, count: Source::ActiveRecord.counter(model, table.children), lookup: Source::ActiveRecord.lookup(model, table.parents))
    names = functions.flat_map(&:names)
    verdict_at = rows && names.index(Feature::RULE)
    key = verdict_at ? Source::ActiveRecord.key(model) : [] #: Array[String]
    # What a place's counts depend on: the code that classes a row, the
    # columns, children, and parents as the code declares them, and the
    # rows read. A parent's state columns are declared by its own table,
    # so a place kept before a change to them is of other classes. The
    # place keeps exact counts whatever counts says, but a scan begun to
    # hide them and resumed without the switch would write them: the
    # person chose to hide them, and a forgotten flag must not undo it.
    scan = {
      "rowshape" => VERSION, "columns" => table.columns.map(&:to_h), "children" => table.children, "parents" => table.parents.map(&:declared),
      "features" => names, "from" => part.from, "to" => part.to, "sample" => part.sample, "counts" => counts.to_s
    }
    # A place of other constraints holds counts of them, so it is refused
    # as one of other features is. A scan with none keeps the scan's own.
    scan["constraints"] = constraints.map(&:name) unless constraints.empty?
    place = checkpoint&.place(table.name, scan)
    counts = Hash.new(0) #: Hash[Array[String], Integer]
    counts.merge!(place.counts) if place
    read = place ? place.read : 0
    unless place&.done
      progress&.call(table.name, read)
      Source::ActiveRecord.each_batch(model, records: rule, size: batch, part:, after: place&.last) do |batch_rows, last, size|
        unless batch_rows.empty?
          results = functions.map { _1.classes(batch_rows) }
          batch_rows.each_with_index do |row, at|
            classes = results.flat_map { _1.fetch(at) }
            counts[classes] += 1
            verdict = classes.fetch(verdict_at) if verdict_at
            next if verdict.nil? || verdict == Features::Rule::OK

            id = key.map { row.read_attribute(_1) }
            rows&.write(table.name, id.one? ? id.fetch(0) : id, verdict)
          end
        end
        progress&.call(table.name, read += size)
        checkpoint&.keep(table.name, scan, Checkpoint::Place.new(last:, read:, done: false, counts:, written: rows&.size, constraints: nil))
        sleep(pause) if pause.positive?
      end
    end
    counted = place&.constraints || constraints.map do |pending|
      constraint = pending.call
      sleep(pause) if pause.positive?
      constraint
    end
    checkpoint&.keep(table.name, scan, Checkpoint::Place.new(last: nil, read:, done: true, counts:, written: rows&.size, constraints: counted)) unless place&.done
    Census.new(table:, counts: counts.to_h { |classes, count| [Shape.new(features: Features.named(names, classes)), count] }, sample: part.sample,
      constraints: counted.sort_by(&:name))
  end

  # The verdict of today's rule on each row of each model, counted per
  # table, with the rows that break each constraint the rule does not run:
  # each uniqueness validator, and, with a schema (a Hash of settings, a
  # URL, or the name of an environment of the app's database
  # configuration), each NOT NULL, unique index, check, and foreign key
  # that schema declares and the copy lacks. It reads the copy as scan
  # does, and takes its arguments, so a file of it is a shape file whose
  # shapes hold the rule alone (Scan::VERDICTS), which merge, audit, and
  # compare read. rows, when given, takes the key of each row whose
  # verdict is not ok.
  # @rbs models: Array[untyped]
  # @rbs schema: untyped
  # @rbs rows: Verdicts::RowsFile?
  # @rbs progress: (^(String, Integer) -> void)?
  # @rbs from: untyped
  # @rbs to: untyped
  # @rbs sample: Integer?
  # @rbs batch: Integer
  # @rbs tables: Array[String]
  # @rbs failed: (^(String, StandardError) -> void)?
  # @rbs checkpoint: Checkpoint?
  # @rbs pause: Float
  # @rbs counts: :banded | :hidden
  # @rbs except: Array[String]
  # @rbs return: ShapeFile
  def self.verdicts(models, schema: nil, rows: nil, progress: nil, from: nil, to: nil, sample: nil, batch: Source::ActiveRecord::BATCH, tables: [], failed: nil,
    checkpoint: nil, pause: 0.0, counts: :banded, except: [])
    read = lambda do |connection|
      constraints = ->(model, part) { Source::ActiveRecord.constraints(model, schema: connection, part:, except:) }
      scan(models, rule: true, children: false, parents: false, columns: false, progress:, from:, to:, sample:, batch:, tables:, failed:, checkpoint:, pause:, counts:,
        except:, constraints:, rows:)
    end
    schema ? Source::ActiveRecord.with_schema(schema, models.first) { read.call(_1) } : read.call(nil)
  end

  # The table of each model, one model per table, the first, but the
  # tables except names. A name in keys that is no JSON column of these
  # tables, one in parent_columns that is no column of a parent they read,
  # or one in except that names nothing of them, is refused before any row
  # is read: a misspelt name would otherwise scan for hours and keep
  # nothing of it, or keep what the person meant to leave out. A model
  # whose table cannot be read, such as one with no key or no table, or a
  # parent whose table cannot be, goes to failed, which raises by default,
  # and a name of its table is not refused.
  #
  # strict: false drops a name of keys or parent_columns that names
  # nothing, where a file, not a person, gave the names: the scan of
  # another code's copy, which the code of today need not have.
  # @rbs models: Array[untyped]
  # @rbs keys: Array[String]
  # @rbs children: bool
  # @rbs parents: bool
  # @rbs parent_columns: Array[String]
  # @rbs except: Array[String]
  # @rbs strict: bool
  # @rbs failed: ^(String, StandardError) -> void
  # @rbs return: Hash[untyped, Table]
  def self.tables(models, keys: [], children: true, parents: true, parent_columns: [], except: [], strict: true, failed: ->(_, error) { raise error })
    tables = {} #: Hash[untyped, Table]
    unreached = [] #: Array[String]
    offered = [] #: Array[String]
    models.uniq(&:table_name).each do |model|
      # A table left out is not read at all, so one the copy lacks is no
      # error, and a name inside it leaves out nothing more.
      if except.include?(model.table_name)
        unreached << model.table_name
        next
      end
      offered.concat(Source::ActiveRecord.names(model)) unless except.empty?
      tables[model] = Source::ActiveRecord.table(model, keys:, children:, parents:, parent_columns:, except:)
    rescue StandardError => e
      failed.call(model.table_name, e)
      unreached << model.table_name
    end
    names = tables.values.map(&:name).join(", ")
    within = ->(name) { unreached.any? { name == _1 || name.start_with?("#{_1}.") } }
    unknown = except - offered - except.select(&within)
    raise Error, "no table, column, or association #{unknown.join(", ")} to leave out of #{names}" unless unknown.empty?

    kept = tables.values.flat_map { |table| table.columns.select(&:keys).map { "#{table.name}.#{_1.name}" } }
    unknown = keys - kept - keys.select(&within)
    raise Error, "no JSON column #{unknown.join(", ")} in #{names}" if strict && !unknown.empty?

    keyed = keys - unknown
    tables = tables.to_h { |model, table| [model, Source::ActiveRecord.table(model, keys: keyed, children:, parents:, parent_columns:, except:)] } if keyed != keys
    read = tables.values.flat_map { |table| table.parents.flat_map { |parent| parent.columns.map { "#{table.name}.#{parent.name}.#{_1.name}" } } }
    unknown = parent_columns - read - parent_columns.select(&within)
    raise Error, "no parent column #{unknown.join(", ")} in the parents of #{names}" if strict && !unknown.empty?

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
  # features. columns: false leaves out the classes of the columns.
  # @rbs table: Table
  # @rbs rule: bool
  # @rbs columns: bool
  # @rbs count: (^(Array[Features::_Record]) -> Hash[String, Array[Integer]])?
  # @rbs lookup: (^(Array[Features::_Record]) -> Hash[String, Array[Parent::found]])?
  # @rbs return: Array[Features::_Function]
  def self.functions(table, rule: true, columns: true, count: nil, lookup: nil)
    raise Error, "#{table.name} has a column named rule, the name of the rule feature; scan it with rule: false" if rule && table.column(Feature::RULE)

    functions = columns ? [Features::Columns.new(table)] : [] #: Array[Features::_Function]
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

  # The shape files at +paths+, scans of parts of one copy (key ranges,
  # shards, tenants' databases), as one file in which the counts of each
  # table add up (Census#+). A table that two files describe differently
  # is refused with both files named: its shapes were read by other code.
  # A table that a file names as unread is unread in the merge, with the
  # error of the first such file: the others hold the counts of a part of
  # it, which would read as the whole. Files of other switches (Scan) are
  # refused, with the switch and both files: their tables hold other
  # features, or counts that a sum would put back.
  # @rbs paths: Array[String]
  # @rbs return: ShapeFile
  def self.merge(paths)
    first = {} #: Hash[String, String]
    tables = {} #: Hash[String, Census]
    unread = {} #: Hash[String, String]
    scans = [] #: Array[[String, Scan]]
    paths.each do |path|
      file = load(path)
      scans << [path, file.scan]
      first_path, kept = scans.fetch(0)
      if (difference = kept.difference(file.scan))
        what, ours, theirs = difference
        raise Error, "scan differs: #{what} #{ours} in #{first_path}, #{theirs} in #{path}"
      end

      file.unread.each { |name, error| unread[name] ||= error }
      file.tables.each do |name, census|
        unless tables.key?(name)
          first[name] = path
          tables[name] = census
          next
        end
        seen = tables.fetch(name)
        if (table_difference = seen.difference(census))
          what, ours, theirs = table_difference
          raise Error, "#{name} differs: #{what} #{ours} in #{first.fetch(name)}, #{theirs} in #{path}"
        end

        tables[name] = seen + census
      end
    end
    ShapeFile.new(tables: tables.reject { |name, _| unread.key?(name) }, unread:, scan: scans.first&.last || Scan::DEFAULT)
  end

  # Writes +row+, a row of a shape (Census#row, a row line of gaps or rows,
  # or a draw of Rowshape::Hegel.rows), into +model+'s table exactly as
  # given, as an older version of the code could have left it, and gives
  # the record read back: for a row whose type names no class of the code,
  # a record of the table's columns alone, as no find of +model+ reads it.
  # It is the one method of rowshape that writes, and it refuses to run in
  # production.
  # @rbs model: untyped
  # @rbs row: Hash[String | Symbol, untyped]
  # @rbs return: untyped
  def self.plant(model, row) = Source::ActiveRecord.plant(model, row)

  # A row as one line of JSON. A time is written in ISO 8601, which a
  # database and Time.iso8601 both read back. JSON cannot hold a string
  # that is not UTF-8, so such a string is written as Ruby writes its bytes.
  # The values of a parent are a Hash inside the row's, so it goes in too,
  # and a hidden parent's are {"hidden":{...}}, so a reader tells it apart.
  # @rbs row: Hash[String, untyped]
  # @rbs return: String
  def self.json(row) = JSON.generate(plain(row))

  # @rbs value: untyped
  # @rbs return: untyped
  def self.plain(value)
    case value
    when ::Hash then value.transform_values { plain(_1) }
    when Parent::Hidden then {"hidden" => plain(value.state)}
    when ::Time then value.utc.iso8601
    when String then value.valid_encoding? ? value : value.inspect[1...-1]
    else value
    end
  end
end
