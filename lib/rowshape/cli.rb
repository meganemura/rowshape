# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require_relative "../rowshape"

module Rowshape
  # The rowshape command. scan and results run in the root of the app that
  # holds the copy; rows, gaps, and absent read shape files anywhere. The
  # output is for an agent: one fact per line, in a stable order.
  module CLI
    USAGE = <<~TEXT #: String
      usage: rowshape scan MODEL... --out FILE [--no-rule] [--no-children] [--no-parents] [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]... [--progress]
             rowshape rows FILE TABLE
             rowshape gaps PROD_FILE TEST_FILE [--all]
             rowshape absent FILE TABLE [--min-expected N] [--all]
             rowshape results MODEL... [--no-rule] [--no-children] [--no-parents] [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]...
    TEXT

    # @rbs argv: Array[String]
    # @rbs out: IO
    # @rbs err: IO
    # @rbs return: Integer
    def self.run(argv, out: $stdout, err: $stderr)
      command, *args = argv
      case command
      when "scan" then scan(args, out, err)
      when "rows" then rows(args, out)
      when "gaps" then gaps(args, out)
      when "absent" then absent(args, out)
      when "results" then results(args, out)
      else usage(err)
      end
    rescue Usage
      usage(err)
    rescue Error => e
      err.puts e.message
      1
    end

    class Usage < StandardError; end

    # The progress goes to err, where a terminal shows it, or with
    # --progress, where a log keeps it.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs err: IO
    # @rbs return: Integer
    def self.scan(args, out, err)
      rule = !args.delete("--no-rule")
      children = !args.delete("--no-children")
      parents = !args.delete("--no-parents")
      progress = !args.delete("--progress").nil? || err.tty?
      keys = named(args, "--keys")
      parent_columns = named(args, "--parents")
      at = args.index("--out") or raise Usage
      path = args.delete_at(at + 1) or raise Usage
      args.delete_at(at)
      file = Rowshape.scan(models(args), rule:, keys:, children:, parents:, parent_columns:, progress: progress ? progress(err) : nil)
      file.write(path)
      out.puts "wrote #{path}"
      file.tables.sort.each { |name, census| out.puts "#{name} rows=#{census.rows} shapes=#{census.counts.size}" }
      0
    end

    # A line on +err+ at most once a second: the table, the rows read from
    # it so far, and the rows per second since its scan began. A copy of
    # millions of rows takes minutes, and a scan that says nothing for
    # minutes cannot be told from one that hangs. It keeps no place to
    # resume from: a scan holds only counts, and a second scan reads the
    # copy again from the start.
    # @rbs err: IO
    # @rbs clock: ^() -> Float
    # @rbs return: ^(String, Integer) -> void
    def self.progress(err, clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      began = said = clock.call
      lambda do |table, rows|
        now = clock.call
        if rows.zero?
          began = said = now
        elsif now - said >= 1
          said = now
          err.puts "#{table} rows=#{rows} rows/s=#{(rows / (now - began)).round}"
        end
      end
    end

    # The smallest row of each shape of the cover, with the shape it keeps.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.rows(args, out)
      path, name = two(args)
      census = Rowshape.load(path).table(name)
      census.smallest_rows.each do |shape, row|
        children = %(,"children":#{JSON.generate(census.children(shape))}) unless census.table.children.empty?
        parents = %(,"parents":#{Rowshape.json(census.parents(shape))}) unless census.table.parents.empty?
        out.puts %({"count":#{census.counts.fetch(shape)},"shape":#{JSON.generate(shape.to_h)},"row":#{Rowshape.json(row)}#{children}#{parents}})
      end
      0
    end

    # What production has that the tests do not make. Exits 1 when there
    # is anything, so a check can stop on it. --all prints each pair that
    # echoes another on a line of its own.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.gaps(args, out)
      all = !args.delete("--all").nil?
      prod_path, test_path = two(args)
      prod, test = Rowshape.load(prod_path), Rowshape.load(test_path)
      gaps = prod.tables.sort.map { |name, census| census - (test.tables[name] || Census.empty(census.table)) }
      gaps.each { |gap| gap.lines(all:).each { out.puts _1 } }
      gaps.all?(&:empty?) ? 0 : 1
    end

    # Pairs of common features no row holds together, one line per fact.
    # --all prints each pair that echoes another on a line of its own.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.absent(args, out)
      all = !args.delete("--all").nil?
      at = args.index("--min-expected")
      min_expected = at ? Float(args.delete_at(at + 1).to_s, exception: false) || raise(Usage) : 5
      args.delete_at(at) if at
      path, name = two(args)
      Rowshape.load(path).table(name).absent_lines(min_expected:, all:).each { out.puts _1 }
      0
    end

    # Each row's shape with its table and id, as JSON Lines. The ids stay
    # with the copy: this is for comparing two states of one copy, not for
    # leaving it.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.results(args, out)
      rule = !args.delete("--no-rule")
      children = !args.delete("--no-children")
      parents = !args.delete("--no-parents")
      keys = named(args, "--keys")
      parent_columns = named(args, "--parents")
      Rowshape.tables(models(args), keys:, children:, parents:, parent_columns:).each do |model, table|
        function = Rowshape.features(table, rule:, count: Source::ActiveRecord.counter(model, table.children), lookup: Source::ActiveRecord.lookup(model, table.parents))
        Source::ActiveRecord.each_result(model, function) do |result|
          out.puts JSON.generate(result.merge(key: result.fetch(:key).map(&:to_a)))
        end
      end
      0
    end

    # Takes each +flag+ NAME out of args, such as --keys TABLE.COLUMN.
    # @rbs args: Array[String]
    # @rbs flag: String
    # @rbs return: Array[String]
    def self.named(args, flag)
      names = [] #: Array[String]
      while (at = args.index(flag))
        args.delete_at(at)
        name = args.delete_at(at)
        raise Usage if name.nil? || name.start_with?("-")

        names << name
      end
      names
    end

    # Loads the app in the current directory and finds each model by name.
    # @rbs names: Array[String]
    # @rbs return: Array[untyped]
    def self.models(names)
      raise Usage if names.empty? || names.any? { _1.start_with?("-") }

      environment = ::File.expand_path("config/environment.rb")
      raise Error, "no config/environment.rb in #{Dir.pwd}; run rowshape in the root of the app" unless ::File.exist?(environment)

      require environment
      names.map { |name| Object.const_get(name) }
    rescue NameError => e
      raise Error, "no model #{e.name}"
    end

    # @rbs args: Array[String]
    # @rbs return: [String, String]
    def self.two(args)
      raise Usage unless args.size == 2 && args.none? { _1.start_with?("-") }

      [args.fetch(0), args.fetch(1)]
    end

    # @rbs err: IO
    # @rbs return: Integer
    def self.usage(err)
      err.puts USAGE
      2
    end
  end
end
