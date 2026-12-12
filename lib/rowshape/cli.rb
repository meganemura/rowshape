# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require_relative "../rowshape"

module Rowshape
  # The rowshape command. scan, verdicts, and results run in the root of
  # the app that holds the copy; merge, audit, rows, gaps, absent, and
  # compare read shape files anywhere. The output is for an agent: one fact
  # per line, in a stable order.
  module CLI
    USAGE = <<~TEXT #: String
      usage: rowshape scan [MODEL...] [--all] [--table NAME]... --out FILE [--no-rule] [--no-children] [--no-parents]
                           [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]... [--except NAME]... [--counts hidden]
                           [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N] [--resume] [--pause MS]
             rowshape verdicts [MODEL...] [--all] [--table NAME]... --out FILE [--schema-from NAME] [--no-schema] [--except NAME]... [--counts hidden]
                               [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N] [--resume] [--pause MS]
             rowshape compare BASE_FILE HEAD_FILE [--combinations] [--declared FILE | --json]
             rowshape merge FILE... --out FILE
             rowshape audit FILE
             rowshape rows FILE TABLE
             rowshape gaps PROD_FILE TEST_FILE [TABLE...] [--summary] [--all] [--decided FILE]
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
      when "scan" then read(args, out, err, verdicts: false)
      when "verdicts" then read(args, out, err, verdicts: true)
      when "compare" then compare(args, out)
      when "merge" then merge(args, out)
      when "audit" then audit(args, out)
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
    # --progress, where a log keeps it. --all reads every model of the app
    # after the ones named, and --table a table the code has no model of.
    # --except leaves a table, a column, an association, or a parent's
    # state column out of the file, by name and by class (Rowshape.scan).
    # A table that cannot be read is said on err with its error, at once,
    # and named in the file and on out; the others are read and written,
    # and the command exits 1.
    #
    # --resume keeps the scan's place in FILE.checkpoint beside the file,
    # goes on from the place kept there, and deletes it once the file is
    # written with every table read. A scan without --resume refuses to
    # start where a place is kept: one that forgot the flag would read
    # again for hours what the scan that stopped had read. --pause waits
    # MS milliseconds after each batch. Ctrl-C stops the scan with exit
    # code 130, as a shell gives a command an interrupt stopped.
    #
    # verdicts reads the copy the same way into a file of verdicts
    # (Rowshape.verdicts), and the key of each row whose verdict is not ok
    # into FILE.rows beside it, which stays with the copy as the
    # checkpoint does; a resumed scan cuts it to the place it goes on
    # from. Its schema is the test environment's database unless
    # --schema-from names another environment or a URL, and --no-schema
    # reads none. The switches of the features it does not read, the
    # rule's, the children's, the parents', and the keys', are refused.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs err: IO
    # @rbs verdicts: bool
    # @rbs return: Integer
    def self.read(args, out, err, verdicts:)
      rule = verdicts || !args.delete("--no-rule")
      children = !verdicts && !args.delete("--no-children")
      parents = !verdicts && !args.delete("--no-parents")
      keys = verdicts ? [] : values(args, "--keys") #: Array[String]
      parent_columns = verdicts ? [] : values(args, "--parents") #: Array[String]
      no_schema = verdicts && !args.delete("--no-schema").nil?
      schema_from = value(args, "--schema-from") if verdicts
      raise Usage if no_schema && schema_from

      schema = no_schema ? nil : schema_from || "test"
      progress = !args.delete("--progress").nil? || err.tty?
      all = !args.delete("--all").nil?
      resume = !args.delete("--resume").nil?
      tables = values(args, "--table")
      except = values(args, "--except")
      path = value(args, "--out") or raise Usage
      from, to = %w[--from --to].map { |flag| value(args, flag)&.then { Integer(_1, 10, exception: false) || _1 } }
      sample = count(args, "--sample")
      batch = count(args, "--batch") || Source::ActiveRecord::BATCH
      pause = count(args, "--pause") || 0
      counts = value(args, "--counts")&.then { |word| ShapeFile::COUNTS.find { _1.to_s == word } || raise(Usage) } || :banded
      raise Usage if args.empty? && !all && tables.empty?

      checkpoint = Checkpoint.new("#{path}.checkpoint")
      raise Error, "#{checkpoint.path} holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again" if !resume && checkpoint.exist?

      models = models(args)
      models += Source::ActiveRecord.models if all
      # One line for one table: Postgres writes its message over several.
      failed = ->(table, error) { err.puts "#{table}: #{error.class}: #{error.message.lines.first&.chomp}" }
      rows = Verdicts::RowsFile.new("#{path}.rows", from: resume ? checkpoint.written : 0) if verdicts
      file = begin
        reading = {progress: progress ? progress(err) : nil, from:, to:, sample:, batch:, tables:, failed:, checkpoint: resume ? checkpoint : nil, pause: pause / 1000.0, counts:, except:}
        if verdicts
          Rowshape.verdicts(models, schema:, rows:, **reading)
        else
          Rowshape.scan(models, rule:, keys:, children:, parents:, parent_columns:, **reading)
        end
      rescue Interrupt
        # A stop the person asked for: no backtrace, and the way on.
        err.puts(resume && checkpoint.exist? ? "stopped: run the same command to go on from #{checkpoint.path}" : "stopped")
        return 130
      ensure
        rows&.close
      end
      status = wrote(file, path, out, also: rows&.path)
      checkpoint.clear if resume && file.unread.empty?
      status
    end

    # The files of parts of one copy, as one file whose counts add up.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.merge(args, out)
      path = value(args, "--out") or raise Usage
      raise Usage if args.empty? || args.any? { _1.start_with?("-") }

      wrote(Rowshape.merge(args), path, out)
    end

    # Writes +file+ to +path+, and says so with the rows and shapes of
    # each table, or the error of a table that was not read. It gives 1
    # when a table was not read, so a script that runs it stops. A file
    # that hides its counts says no rows: it holds none to say.
    # @rbs file: ShapeFile
    # @rbs path: String
    # @rbs out: IO
    # @rbs also: String?
    # @rbs return: Integer
    def self.wrote(file, path, out, also: nil)
      file.write(path)
      out.puts "wrote #{path}"
      out.puts "wrote #{also}" if also
      read = file.tables.map do |name, census|
        [name, "#{name}#{" rows=#{census.rows}" unless file.scan.hidden?} shapes=#{census.counts.size}#{" sample=1/#{census.sample}" if census.sample}"]
      end
      unread = file.unread.map { |name, error| [name, "#{name} error #{error}"] }
      (read + unread).sort_by(&:first).each { out.puts _1.last }
      file.unread.empty? ? 0 : 1
    end

    # @rbs!
    #   interface _Output
    #     def puts: (String) -> void
    #   end

    # A line on +err+ at most once a second: the table, the rows read from
    # it so far, and the rows per second since its scan began. A copy of
    # millions of rows takes minutes, and a scan that says nothing for
    # minutes cannot be told from one that hangs. A table's scan begins
    # with its first call, which a resumed scan makes with the rows read
    # before it stopped, so the rate counts the rows this run read.
    # @rbs err: _Output
    # @rbs clock: ^() -> Float
    # @rbs return: ^(String, Integer) -> void
    def self.progress(err, clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      began = said = clock.call
      current = nil #: String?
      start = 0
      lambda do |table, rows|
        now = clock.call
        if table != current || rows.zero?
          current, start = table, rows
          began = said = now
        elsif now - said >= 1
          said = now
          err.puts "#{table} rows=#{rows} rows/s=#{((rows - start) / (now - began)).round}"
        end
      end
    end

    # Reads FILE against the grammar of a shape file, which every command
    # does as it reads one, and prints the strings that are no word of
    # rowshape's own: what a person reads before the file leaves the copy.
    # A file outside the grammar is refused, with exit code 1, as every
    # command refuses it.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.audit(args, out)
      raise Usage unless args.size == 1

      Grammar.audit(Rowshape.load(args.fetch(0))).each { out.puts _1 }
      0
    end

    # The smallest row of each shape of the cover, with the shape it keeps,
    # and its count unless the file hid them.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.rows(args, out)
      path, name = two(args)
      file = Rowshape.load(path)
      census = file.table(name)
      census.smallest_rows.each do |shape, row|
        fields = [] #: Array[String]
        fields << %("count":#{census.counts.fetch(shape)}) unless file.scan.hidden?
        fields << %("shape":#{JSON.generate(shape.to_h)})
        fields << %("row":#{Rowshape.json(row)})
        fields << %("children":#{JSON.generate(census.children(shape))}) unless census.table.children.empty?
        fields << %("parents":#{Rowshape.json(census.parents(shape))}) unless census.table.parents.empty?
        out.puts "{#{fields.join(",")}}"
      end
      0
    end

    # What production has that the tests do not make. Exits 1 when there
    # is anything, so a check can stop on it. --all prints each feature and
    # each pair that echoes another on a line of its own. A table either
    # file could not read is named first, and has no gap lines: its gaps
    # are not known, so the command exits 1 for it too. Then a table either
    # file holds as a sample: a sample misses the rare shapes, and the gaps
    # that follow can miss them too, or name a shape the tests' sample
    # missed.
    #
    # TABLE... prints the lines of the tables named alone, and exits by
    # them alone, so a team takes a table at a time. --summary prints one
    # line per table instead, the most rows first (summary): the first
    # reading of a large app, where every line of every table is a wall.
    #
    # Files whose scans read other features, the rule, the children, or
    # the parents, are refused: a feature one side never read would be a
    # gap, or no gap, by the switch alone. Their counts may differ: only
    # PROD's are printed, and none when PROD hid them.
    #
    # Files of two versions of the code are compared: each way TEST
    # declares a table unlike PROD is a line before the gaps, and the
    # command exits 1 for it, and a feature is a gap only where both
    # declare it alike (Comparison). Two scans of production a month apart,
    # the newer as PROD, give the drift of its rows.
    #
    # --decided FILE leaves out the gaps and differences the file decides
    # (Decided), prints each of its lines that is no longer one as stale,
    # and ends with how many it decided. A stale line exits 1, so the file
    # shrinks when the tests catch up or the data is fixed. An error or a
    # sample line cannot be decided: the gaps it stands for are not known.
    # A line of a table not named is neither decided nor stale.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.gaps(args, out)
      all = !args.delete("--all").nil?
      summary = !args.delete("--summary").nil?
      decided = value(args, "--decided")
      raise Usage if args.size < 2 || args.any? { _1.start_with?("-") }

      prod_path, test_path = args.fetch(0), args.fetch(1)
      names = args.drop(2)
      prod, test = Rowshape.load(prod_path), Rowshape.load(test_path)
      decided = decided&.then { Decided.read(_1) }
      if (difference = prod.scan.difference(test.scan, %i[columns rule children parents]))
        what, ours, theirs = difference
        raise Error, "scan differs: #{what} #{ours} in #{prod_path}, #{theirs} in #{test_path}"
      end

      known_names = prod.tables.keys | prod.unread.keys | test.unread.keys
      missing = names.find { !known_names.include?(_1) }
      raise Error, "no table #{missing} in #{prod_path}" if missing

      named = ->(name) { names.empty? || names.include?(name) }
      table_of = ->(line) { line[/\A[^ .]+/].to_s }
      files = [[prod_path, prod], [test_path, test]] #: Array[[String, ShapeFile]]
      unread = [] #: Array[[String, String, String]]
      samples = [] #: Array[[String, Integer, String]]
      files.each do |path, file|
        file.unread.sort.each { |name, error| unread << [name, error, path] if named.call(name) }
        file.tables.sort.each do |name, census|
          sample = census.sample
          samples << [name, sample, path] if sample && named.call(name)
        end
      end
      unknown = prod.unread.keys | test.unread.keys
      known = prod.tables.reject { |name, _| test.unread.key?(name) || !named.call(name) }.sort.map { |name, census| [census, test.tables[name] || Census.empty(census.table)] } #: Array[[Census, Census]]
      differences = known.flat_map { |ours, theirs| Comparison.differences(ours, theirs) }
      gaps = known.map { |ours, theirs| ours.gap(theirs, comparable: Comparison.comparable(ours, theirs)) }
      chosen, stale = decided&.judge(differences + gaps.flat_map { _1.keys(all:) },
        unknown: ->(line) { unknown.include?(table_of.call(line)) || !named.call(table_of.call(line)) },
        echoes: gaps.map { _1.echoes(all:) }.reduce({}, :merge), reads: gaps.map { _1.reads(all:) }.reduce({}, :merge)) || [Set.new, []]
      left = differences - chosen.to_a
      kept = chosen.empty? ? gaps : gaps.map { _1.without(chosen, all:) }
      if summary
        summary(out, unread:, samples:, differences: left, gaps: kept, decided: decided && chosen, stale:, all:, counts: !prod.scan.hidden?)
      else
        unread.each { |name, error, path| out.puts "#{name} error #{error} in #{path}: its rows were not read" }
        samples.each { |name, sample, path| out.puts "#{name} sample 1/#{sample} in #{path}: a shape few rows hold can be missing" }
        left.each { out.puts _1 }
        kept.each { |gap| gap.lines(all:, counts: !prod.scan.hidden?).each { out.puts _1 } }
        stale.each { out.puts "stale #{_1}" }
      end
      out.puts "#{chosen.size} decided" if decided
      kept.all?(&:empty?) && left.empty? && unread.empty? && stale.empty? ? 0 : 1
    end

    # One line per table that gaps would print a line of, as "<table>
    # rows=N features=N pairs=N", with decided=N where a file decided, and
    # stale=N, differences=N, and sample=1/N where there are any: rows is
    # the rows of the shapes that hold any gap of the table, a lower bound
    # as a count of a file is, and features and pairs the lines gaps
    # prints. A table either file could not read is "<table> unread=Class"
    # and comes first, as its error line does; then the tables by their
    # rows, the most first, or by their lines where the file hid its
    # counts.
    # @rbs out: IO
    # @rbs unread: Array[[String, String, String]]
    # @rbs samples: Array[[String, Integer, String]]
    # @rbs differences: Array[String]
    # @rbs gaps: Array[Gap]
    # @rbs decided: Set[String]?
    # @rbs stale: Array[String]
    # @rbs all: bool
    # @rbs counts: bool
    # @rbs return: void
    def self.summary(out, unread:, samples:, differences:, gaps:, decided:, stale:, all:, counts:)
      table_of = ->(line) { line[/\A[^ .]+/].to_s }
      unread.map(&:first).uniq.each { |name| out.puts "#{name} unread=#{unread.find { _1.first == name }&.at(1)}" }
      by_name = gaps.to_h { [_1.census.table.name, _1] }
      names = (by_name.keys + differences.map(&table_of) + stale.map(&table_of) + samples.map(&:first) + (decided || []).map(&table_of)).uniq - unread.map(&:first)
      lines = names.filter_map do |name|
        gap = by_name.fetch(name, nil)
        features, pairs = gap ? [gap.singles(all).size, gap.groups(all).size] : [0, 0]
        rows = gap ? gap.rows : 0
        sample = samples.find { _1.first == name }
        counted = {"stale" => stale.count { table_of.call(_1) == name }, "differences" => differences.count { table_of.call(_1) == name }}
        mine = decided&.count { table_of.call(_1) == name }
        # A table with nothing to read is left out, as gaps prints no line
        # of it: on an app of many tables, most have none.
        next if features + pairs + counted.values.sum + mine.to_i == 0 && !sample

        fields = [("rows=#{rows}" if counts), "features=#{features}", "pairs=#{pairs}"]
        fields << "decided=#{mine}" if mine
        counted.each { |field, count| fields << "#{field}=#{count}" if count.positive? }
        fields << "sample=1/#{sample[1]}" if sample
        [[-(counts ? rows : features + pairs), name], "#{name} #{fields.compact.join(" ")}"]
      end
      lines.sort_by(&:first).each { out.puts _1.last }
    end

    # Pairs of common features no row holds together, one line per fact.
    # --all prints each pair that echoes another on a line of its own. A
    # pair is absent by how many rows hold each feature, so a file that
    # hid its counts is refused: every count is 1 there, and the pairs it
    # gave would be pairs of shapes, not of rows.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.absent(args, out)
      all = !args.delete("--all").nil?
      at = args.index("--min-expected")
      min_expected = at ? Float(args.delete_at(at + 1).to_s, exception: false) || raise(Usage) : 5
      args.delete_at(at) if at
      path, name = two(args)
      file = Rowshape.load(path)
      raise Error, "#{path} hides its counts, and absent weighs each pair by them" if file.scan.hidden?

      file.table(name).absent_lines(min_expected:, all:).each { out.puts _1 }
      0
    end

    # The targets whose counts two files of rowshape verdicts write
    # unlike, BASE's code before a change of the rules and HEAD's after it
    # on the same copy: each error of a table's rule, as "<table> error
    # <error>", and each constraint, one line each as "<target>: <before>
    # -> <after>" (Verdicts.compare). --combinations prints each verdict
    # too, the set of a row's errors, as "<table> rule <verdict>": a row
    # whose old error stays and that gains a new one moves between two of
    # them, which says less of the change than the new error's line. A
    # table either file could not read is named first and compared no
    # further. Exits 1 when anything differs, so a check can stop on it.
    #
    # --declared FILE reads the differences a team expects (Declared):
    # each one met is left out, each one the files do not meet is a
    # mismatch line, each difference it does not declare is printed, and
    # it ends with how many it declared. It exits 1 for a difference not
    # declared and for a mismatch. A declaration may name an error or a
    # verdict, and a verdict it does not declare is printed only with
    # --combinations.
    # --json prints each difference, and each table not read, as one line
    # of JSON, for a tool to read.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.compare(args, out)
      json = !args.delete("--json").nil?
      combinations = !args.delete("--combinations").nil?
      declared = value(args, "--declared")
      raise Usage if json && declared

      base_path, head_path = two(args)
      base, head = Rowshape.load(base_path), Rowshape.load(head_path)
      declared = declared&.then { Verdicts::Declared.read(_1) }
      differences = Verdicts.compare(base, head, base_path:, head_path:, combinations:)
      files = [[base_path, base], [head_path, head]] #: Array[[String, ShapeFile]]
      unread = [] #: Array[[String, String, String]]
      files.each do |path, file|
        file.unread.sort.each { |name, error| unread << [name, error, path] }
      end
      left_out = unread.map(&:first)
      known = ->(target) { !left_out.include?(target[/\A[^ .]+/]) }
      differences = differences.select { known.call(_1.target) }
      if json
        unread.each { |name, error, path| out.puts JSON.generate({table: name, unread: error, file: path}) }
        differences.each { out.puts JSON.generate(_1.to_h) }
        return differences.empty? && unread.empty? ? 0 : 1
      end

      unread.each { |name, error, path| out.puts "#{name} error #{error} in #{path}: its rows were not read" }
      unless declared
        differences.each { out.puts _1.line }
        return differences.empty? && unread.empty? ? 0 : 1
      end

      before, after = Verdicts.values(base), Verdicts.values(head)
      found = (before.keys | after.keys).select(&known).to_h do |target|
        observation, was = before[target] || [after.fetch(target).first, Verdicts::Value::ZERO]
        [target, [observation, was, after[target]&.last || Verdicts::Value::ZERO]] #: [String, [String, Verdicts::Value, Verdicts::Value]]
      end
      met, unmet = declared.judge(found)
      named = declared.rows.map { _1[1] }
      undeclared = differences.reject { named.include?(_1.target) }
      undeclared.each { out.puts _1.line }
      unmet.each { out.puts _1 }
      out.puts "#{met.size} declared"
      undeclared.empty? && unmet.empty? && unread.empty? ? 0 : 1
    end

    # Each row's features with its table and id, as JSON Lines, to find
    # the rows of a gap line or a shape in the copy. The ids stay with the
    # copy. To count the rows a change of the rules turns wrong, run
    # verdicts on each side and compare.
    # @rbs args: Array[String]
    # @rbs out: IO
    # @rbs return: Integer
    def self.results(args, out)
      rule = !args.delete("--no-rule")
      children = !args.delete("--no-children")
      parents = !args.delete("--no-parents")
      keys = values(args, "--keys")
      parent_columns = values(args, "--parents")
      raise Usage if args.empty?

      Rowshape.tables(models(args), keys:, children:, parents:, parent_columns:).each do |model, table|
        function = Rowshape.features(table, rule:, count: Source::ActiveRecord.counter(model, table.children), lookup: Source::ActiveRecord.lookup(model, table.parents))
        Source::ActiveRecord.each_result(model, function) do |result|
          out.puts JSON.generate(result.merge(key: result.fetch(:key).map(&:to_a)))
        end
      end
      0
    end

    # Takes +flag+ and the value after it out of args, and gives the value,
    # or nil when args has no +flag+. A value can start with one -, as a
    # negative key does, but not with --, as the next flag does.
    # @rbs args: Array[String]
    # @rbs flag: String
    # @rbs return: String?
    def self.value(args, flag)
      at = args.index(flag) or return
      args.delete_at(at)
      value = args.delete_at(at)
      raise Usage if value.nil? || value.start_with?("--")

      value
    end

    # Takes +flag+ and the whole number of 1 or more after it out of args.
    # @rbs args: Array[String]
    # @rbs flag: String
    # @rbs return: Integer?
    def self.count(args, flag)
      text = value(args, flag) or return
      count = Integer(text, 10, exception: false)
      raise Usage unless count&.positive?

      count
    end

    # Takes each +flag+ and the value after it out of args, such as each
    # --keys TABLE.COLUMN.
    # @rbs args: Array[String]
    # @rbs flag: String
    # @rbs return: Array[String]
    def self.values(args, flag)
      values = [] #: Array[String]
      while (at = args.index(flag))
        args.delete_at(at)
        value = args.delete_at(at)
        raise Usage if value.nil? || value.start_with?("-")

        values << value
      end
      values
    end

    # Loads the app in the current directory and finds each model by name.
    # @rbs names: Array[String]
    # @rbs return: Array[untyped]
    def self.models(names)
      raise Usage if names.any? { _1.start_with?("-") }

      environment = ::File.expand_path("config/environment.rb")
      raise Error, "no config/environment.rb in #{Dir.pwd}; run rowshape in the root of the app" unless ::File.exist?(environment)

      # An exception during boot need not name a constant at all. Only
      # after the app loads do we know which model we were looking for.
      begin
        require environment
      rescue NameError => e
        raise Error, "#{Grammar.named(e.class)} loading config/environment.rb"
      end
      names.map do |name|
        Object.const_get(name)
      rescue NameError
        raise Error, "no model #{name}"
      end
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
