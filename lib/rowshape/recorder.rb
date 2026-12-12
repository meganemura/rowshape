# rbs_inline: enabled
# frozen_string_literal: true

require "fileutils"
require_relative "../rowshape"

module Rowshape
  # Records the shapes of the rows a test suite makes, test by test, into
  # a shape file gaps reads as the TEST side. A test that builds its rows
  # through factories or the app's own commands rolls them back when it
  # ends, so a scan of the test database after the suite finds the
  # fixtures alone, and gaps would name every shape the tests make as one
  # they never make.
  #
  # It watches which tables each statement writes (Source::ActiveRecord
  # .watch). At record, which the suite calls as a test ends and before
  # its transaction rolls back, it reads each table written since the last
  # record whole, through the scan's own census, and each table whose
  # features read one of them: a loan added changes its member's count of
  # loans. A test database holds the fixtures and one test's rows, so the
  # read is small. The first record reads every table, so the fixtures
  # count where no test writes their table.
  #
  # A row is counted again by each test that reads its table, so the
  # counts of the file are not counts of rows: a shape is there, at least
  # once, or it is not, and that is all gaps asks of the TEST side.
  #
  # like takes the switches, the JSON keys, and the parent columns from
  # production's file, and the models from its tables, so the two files
  # cannot hold other features by a forgotten option; gaps refuses files
  # whose switches differ. The file does not say what a scan left out, so
  # except is given as the scan was. The recorder knows no test framework:
  # the suite calls watch, record, and write from its own hooks.
  class Recorder
    # @rbs @out: String
    # @rbs @models: Array[untyped]?
    # @rbs @scan: Scan
    # @rbs @keys: Array[String]
    # @rbs @parent_columns: Array[String]
    # @rbs @except: Array[String]
    # @rbs @strict: bool
    # @rbs @pid: Integer
    # @rbs @lock: Thread::Mutex
    # @rbs @written: Set[String]
    # @rbs @tables: Hash[String, Census]
    # @rbs @unread: Hash[String, String]
    # @rbs @built: Hash[untyped, Table]?
    # @rbs @reached: Hash[String, Array[String]]
    # @rbs @first: bool
    # @rbs @subscriber: untyped

    attr_reader :out #: String

    # out is the file write writes. models are the models whose tables it
    # records: by default a model of each of like's tables, the one named
    # after the table where several read it, or every model of the app
    # without like. The other options are the scan's own.
    # @rbs out: String
    # @rbs like: String?
    # @rbs models: Array[untyped]?
    # @rbs rule: bool
    # @rbs keys: Array[String]
    # @rbs children: bool
    # @rbs parents: bool
    # @rbs parent_columns: Array[String]
    # @rbs except: Array[String]
    # @rbs counts: :banded | :hidden
    # @rbs return: void
    def initialize(out:, like: nil, models: nil, rule: true, keys: [], children: true, parents: true, parent_columns: [], except: [], counts: :banded)
      @out = out
      @except = except
      @pid = Process.pid
      @lock = Thread::Mutex.new
      @written = Set.new
      @tables = {}
      @unread = {}
      @built = nil
      @reached = {}
      @first = true
      @subscriber = nil
      file = like && Rowshape.load(like)
      unless file
        @models, @scan, @keys, @parent_columns, @strict = models, Scan.new(columns: true, rule:, children:, parents:, counts:), keys, parent_columns, true
        return
      end

      censuses = file.tables.values
      @scan = file.scan
      @keys = censuses.flat_map { |census| census.table.columns.select(&:keys).map { "#{census.table.name}.#{_1.name}" } }
      @parent_columns = censuses.flat_map do |census|
        census.table.parents.flat_map { |parent| parent.columns.map { "#{census.table.name}.#{parent.name}.#{_1.name}" } }
      end
      # Today's code may lack a key or a parent column the scan of last
      # month named; the difference is then a line of gaps, not a refusal.
      @strict = false
      @models = models || Source::ActiveRecord.models_of(file.tables.keys)
    end

    # Starts noting which tables each statement writes. Call it once, as
    # the suite loads; it gives back the recorder.
    # @rbs return: self
    def watch
      @subscriber ||= Source::ActiveRecord.watch { |tables| @lock.synchronize { @written.merge(tables) } }
      self
    end

    # @rbs return: self
    def unwatch
      Source::ActiveRecord.unwatch(@subscriber) if @subscriber
      @subscriber = nil
      self
    end

    # Adds the shapes of each table written since the last record, and of
    # each table whose features read one of them, read whole as the test
    # sees them. Call it as each test ends, before its transaction rolls
    # back.
    # @rbs return: self
    def record
      written = @lock.synchronize { @written.to_a.tap { @written.clear } }
      built.each do |model, table|
        next unless @first || written.include?(table.name) || @reached.fetch(table.name).intersect?(written)

        census = Rowshape.census(model, table, rule: @scan.rule, part: Part::WHOLE, batch: Source::ActiveRecord::BATCH, progress: nil, checkpoint: nil, pause: 0.0, counts: @scan.counts)
        held = @tables.fetch(table.name, nil)
        @tables[table.name] = held ? held + census : census
      rescue StandardError => e
        # A table the tests' database cannot read is named in the file, as
        # a scan names it, and gaps says its gaps are not known.
        @unread[table.name] = Grammar.named(e.class)
      end
      @first = false
      self
    end

    # Writes what the suite recorded. In a process the suite forked from
    # the one that made the recorder, a parallel worker, it writes this
    # worker's part beside out; in that one, it adds the parts the workers
    # wrote to what it recorded, writes out, and deletes the parts. So the
    # same call goes in the worker's last hook and in the suite's.
    # @rbs return: String
    def write
      FileUtils.mkdir_p(File.dirname(out))
      unless Process.pid == @pid
        path = part(Process.pid.to_s)
        file.write(path)
        return path
      end

      parts = Dir[part("*")].sort
      parts.each do |path|
        Rowshape.load(path).then do |done|
          done.tables.each { |name, census| @tables[name] = @tables[name]&.+(census) || census }
          @unread.merge!(done.unread) { |_, first, _| first }
        end
      end
      file.write(out)
      FileUtils.rm_f(parts)
      out
    end

    # The shape file of what was recorded, as write writes it.
    # @rbs return: ShapeFile
    def file = ShapeFile.new(tables: @tables.reject { |name, _| @unread.key?(name) }, unread: @unread, scan: @scan)

    private

    # The tables of the models, read once, when the first test ends: the
    # app has loaded its models and connected by then.
    # @rbs return: Hash[untyped, Table]
    def built
      @built ||= begin
        failed = ->(name, error) { @unread[name] = Grammar.named(error.class) }
        models = @models || Source::ActiveRecord.models
        tables = Rowshape.tables(models, keys: @keys, children: @scan.children, parents: @scan.parents, parent_columns: @parent_columns, except: @except, strict: @strict, failed:)
        @reached = tables.to_h { |model, table| [table.name, Source::ActiveRecord.reached(model, table)] }
        tables
      end
    end

    # A worker's part, named by the process that made the recorder, so a
    # part a run that stopped left is not added to another run's file.
    # @rbs worker: String
    # @rbs return: String
    def part(worker) = "#{out}.#{@pid}-#{worker}.part"
  end
end
