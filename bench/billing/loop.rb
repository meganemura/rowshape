# frozen_string_literal: true

# Runs the whole loop of skills/rowshape/SKILL.md on the billing stand-in's
# copy, the way a team would, and prints a table of times and counts for
# each step:
#
#   1. scan --all in key ranges, four processes at once, one of them
#      stopped once and resumed, then merge; and one whole scan beside it
#   2. audit of the merged file, and a search of every file for the values
#      the generator planted
#   3. the suite with the recorder, gaps, the answer key against them, a
#      sample of 1 in 100, and gaps --decided
#   4. the planted tests of test/planted/
#   5. verdicts of today's code and of the stricter one, in parts and
#      merged, then compare, and compare --declared
#   6. the scan's rows per second with the rule, children, and parents on
#      and off, on a slice of the invoices and their line items
#
#   ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 \
#     bundle exec ruby bench/billing/loop.rb [--database billing_copy] [--dir bench/tmp/billing]
#                                            [--steps 1,2,3,4,5,6] [--budget SECONDS]
#
# Every command's output and every file stay in --dir. A step done is not
# run again: delete its files to run it again. With --budget, the loop
# stops each command it runs once that many seconds have passed, as Ctrl-C
# would, and exits 3; the same command run again goes on from there, each
# scan from its checkpoint. The copy must be written first, by
# generate.rb.
require "etc"
require "fileutils"
require "json"
require "optparse"
require "rbconfig"
require_relative "app/billing"
require_relative "answer_key"
require "rowshape"

# The files hold UTF-8 whatever the locale says.
Encoding.default_external = Encoding::UTF_8

module Loop
  ROOT = File.expand_path("../..", __dir__)
  APP = __dir__
  STRICTER = File.join(__dir__, "stricter")
  PEAK = File.join(ROOT, "bench/peak.rb")
  ROWSHAPE = [RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-r", PEAK, File.join(ROOT, "exe/rowshape")].freeze
  PARTS = 4
  # A uuid key cannot hold a number, so the ranged parts leave its table
  # out, and a run of its own reads it whole.
  APART = "api_tokens"
  # The values the generator wrote that no file but the opt-in of --keys
  # may hold: words of names, a number's older form, a removed class and
  # type, JSON text, the email domain, the custom validator's message, and
  # the text of the error of the table the copy lacks.
  PLANTED = %w[Harbor Maple Sato Okafor みなと 山田 Lisbon INV- SeatPlan Voucher net30 example.test cost_center Thank
    is\ not\ a\ number PG:: UndefinedTable relation\ "disputes" card_declined].freeze

  # A command of the loop: its argv, the folder it runs in, its env, the
  # exit statuses that mean it did its work (a scan exits 1 when a table
  # cannot be read, and gaps and compare when they print a line), and,
  # for one part, the seconds after which its first run is stopped.
  Job = Data.define(:name, :argv, :chdir, :env, :ok, :stop_after) do
    def initialize(name:, argv:, chdir: APP, env: {}, ok: [0, 1], stop_after: nil) = super
  end

  class Runner
    attr_reader :dir, :state

    def initialize(dir, budget)
      @dir = dir
      @deadline = budget && Process.clock_gettime(Process::CLOCK_MONOTONIC) + budget
      @path = File.join(dir, "state.json")
      @state = File.exist?(@path) ? JSON.parse(File.read(@path)) : {}
      @lock = Mutex.new
      FileUtils.mkdir_p(File.join(dir, "logs"))
    end

    def done?(name) = @state.dig(name, "done")

    def record(name) = @state.fetch(name)

    # Runs +jobs+ at once, each until it has done its work: a run stopped
    # by its stop_after, or by the budget, is run again with the same
    # argv, which a scan with --resume goes on from.
    def run(*jobs)
      jobs.reject { done?(_1.name) }.map { |job| Thread.new { until done?(job.name) || out_of_time? do once(job) end } }.each(&:join)
      raise Stopped if jobs.any? { !done?(_1.name) }
    end

    def save = @lock.synchronize { File.write(@path, JSON.pretty_generate(@state)) }

    private

    def out_of_time? = @deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= @deadline

    def once(job)
      entry = @lock.synchronize { @state[job.name] ||= {"runs" => [], "done" => false} }
      n = entry["runs"].size + 1
      log = File.join(dir, "logs", "#{job.name}.#{n}")
      env = job.env.merge("ROWSHAPE_BENCH_PEAK" => "#{log}.peak")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      pid = Process.spawn(env, *job.argv, chdir: job.chdir, out: "#{log}.out", err: "#{log}.err")
      stop = job.stop_after if entry["runs"].empty?
      status = watch(pid, started, stop)
      seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      peak = File.exist?("#{log}.peak") ? File.read("#{log}.peak").split.first.to_i : nil
      run = {"seconds" => seconds.round(2), "peak_kb" => peak, "exit" => status.exitstatus, "log" => log}
      run["checkpoint_kb"] = du(checkpoint(job)) if status.exitstatus == 130 && checkpoint(job)
      @lock.synchronize do
        entry["runs"] << run
        entry["done"] = job.ok.include?(status.exitstatus) && (out(job).nil? || File.exist?(out(job)))
      end
      save
      abort "#{job.name} exited #{status.exitstatus.inspect}: #{File.read("#{log}.err").lines.last(5).join}" unless entry["done"] || status.exitstatus == 130
    end

    # Waits for +pid+, and sends it Ctrl-C's INT once +stop+ seconds have
    # passed, or once the budget is out.
    def watch(pid, started, stop)
      sent = false
      loop do
        _, status = Process.wait2(pid, Process::WNOHANG)
        return status if status

        late = stop && Process.clock_gettime(Process::CLOCK_MONOTONIC) - started >= stop
        if !sent && (late || out_of_time?)
          Process.kill("INT", pid)
          sent = true
        end
        sleep 0.2
      end
    end

    # The file a command writes, which it must have written to be done.
    def out(job) = job.argv.include?("--out") ? job.argv.fetch(job.argv.index("--out") + 1) : nil

    def checkpoint(job) = out(job) && File.directory?("#{out(job)}.checkpoint") ? "#{out(job)}.checkpoint" : nil

    def du(path) = Dir.glob(File.join(path, "**", "*")).sum { File.file?(_1) ? File.size(_1) : 0 } / 1024
  end

  class Stopped < StandardError; end

  module_function

  def scan(*args) = [*ROWSHAPE, "scan", *args]

  def rowshape(*args) = [*ROWSHAPE, *args]

  def seconds(entry) = entry["runs"].sum { _1["seconds"] }

  def peak_mb(entry) = (entry["runs"].filter_map { _1["peak_kb"] }.max.to_i / 1024.0).round

  def size_kb(path) = File.exist?(path) ? (File.size(path) / 1024.0).round : 0

  # The cuts of +parts+ key ranges of the largest table, laid end to end.
  def cuts(parts)
    top = ActiveRecord::Base.with_connection { _1.select_value("SELECT max(id) FROM line_items").to_i }
    (1...parts).map { top * _1 / parts }
  end

  def bounds(cuts, part)
    [(["--from", cuts[part - 2].to_s] if part > 1), (["--to", cuts[part - 1].to_s] if part <= cuts.size)].compact.flatten
  end

  # The last rate the scan's progress printed for each table.
  def rates(log)
    File.readlines("#{log}.err").filter_map { _1.match(/\A(\S+) rows=(\d+) rows\/s=(\d+)/) }.to_h { [_1[1], [_1[2].to_i, _1[3].to_i]] }
  end

  def table(rows, head)
    widths = head.each_index.map { |at| ([head] + rows).map { _1[at].to_s.size }.max }
    [head, *rows].map { |row| row.each_with_index.map { |cell, at| cell.to_s.ljust(widths[at]) }.join("  ").rstrip }.join("\n")
  end
end

module Loop
  module_function

  # Step 1: the copy in key ranges, four processes at once, merged, beside
  # one whole scan. The second part is stopped once and resumed.
  def step1(runner, env)
    dir = runner.dir
    cuts = cuts(PARTS)
    parts = (1..PARTS).map do |part|
      Job.new(name: "scan-part-#{part}", env:, stop_after: part == 2 ? 30 : nil,
        argv: scan("--all", "--table", "legacy_charges", "--except", APART, "--resume", "--progress", *bounds(cuts, part), "--out", File.join(dir, "part-#{part}.json")))
    end
    apart = Job.new(name: "scan-apart", env:, argv: scan("ApiToken", "--resume", "--progress", "--out", File.join(dir, "part-apart.json")))
    runner.run(*parts, apart)
    files = [*(1..PARTS).map { File.join(dir, "part-#{_1}.json") }, File.join(dir, "part-apart.json")]
    runner.run(Job.new(name: "merge", env:, argv: rowshape("merge", *files, "--out", File.join(dir, "merged.json"))))
    runner.run(Job.new(name: "scan-whole", env:, argv: scan("--all", "--table", "legacy_charges", "--resume", "--progress", "--out", File.join(dir, "whole.json"))))

    outputs = {**(1..PARTS).to_h { ["scan-part-#{_1}", "part-#{_1}.json"] }, "scan-apart" => "part-apart.json", "merge" => "merged.json", "scan-whole" => "whole.json"}
    rows = outputs.map do |name, out|
      entry = runner.record(name)
      stopped = entry["runs"].find { _1["exit"] == 130 }
      [name, entry["runs"].size, format("%.1f", seconds(entry)), peak_mb(entry), size_kb(File.join(dir, out)), stopped ? "stopped once, #{stopped["checkpoint_kb"]} kB kept" : ""]
    end
    report = ["cuts of line_items.id: #{cuts.join(", ")}", table(rows, %w[command runs seconds peak_MB file_kB checkpoint])]
    stopped = runner.record("scan-part-2")["runs"].find { _1["exit"] == 130 }
    report << "the stopped part said: #{File.readlines("#{stopped["log"]}.err").last.chomp}" if stopped
    parallel = parts.map { seconds(runner.record(_1.name)) }.max
    report << format("parts at once: %.1f s, then merge %.1f s; whole: %.1f s", parallel, seconds(runner.record("merge")), seconds(runner.record("scan-whole")))

    rates = runner.record("scan-whole")["runs"].map { rates(_1["log"]) }.reduce({}, :merge)
    report << table(rates.select { _2.first >= 100_000 }.sort_by { -_2.first }.map { |name, (read, rate)| [name, read, rate] }, %w[table rows rows/s])
    report << compare_files(File.join(dir, "merged.json"), File.join(dir, "whole.json"))
    report.join("\n\n")
  end

  # Whether the merged file holds the whole scan's tables and shapes, and
  # each count at most the whole's, as a merge of banded counts must.
  def compare_files(merged_path, whole_path)
    merged, whole = Rowshape.load(merged_path), Rowshape.load(whole_path)
    lines = ["tables: merged #{merged.tables.size}, whole #{whole.tables.size}, unread #{merged.unread.keys.join(",")} and #{whole.unread.keys.join(",")}"]
    below = above = shapes = 0
    (merged.tables.keys | whole.tables.keys).sort.each do |name|
      ours, theirs = merged.tables[name], whole.tables[name]
      next lines << "#{name}: only in one file" unless ours && theirs
      lines << "#{name}: declared otherwise" unless ours.table == theirs.table
      lines << "#{name}: shapes differ, #{(ours.counts.keys - theirs.counts.keys).size} only merged, #{(theirs.counts.keys - ours.counts.keys).size} only whole" unless ours.counts.keys.sort_by(&:to_s) == theirs.counts.keys.sort_by(&:to_s)
      ours.counts.each do |shape, count|
        whole_count = theirs.counts[shape] or next
        shapes += 1
        below += 1 if count < whole_count
        above += 1 if count > whole_count
      end
    end
    lines << "#{shapes} shapes in both; merged count below the whole's #{below}, above #{above}"
    lines.join("\n")
  end

  # Step 2: what the file holds, as audit lists it, a scan of the accounts
  # with --keys on their per-tenant settings, and a search of every file
  # the loop wrote for the values the generator planted.
  def step2(runner, env)
    dir = runner.dir
    runner.run(Job.new(name: "audit", env:, ok: [0], argv: rowshape("audit", File.join(dir, "merged.json"))),
      Job.new(name: "scan-keyed", env:, argv: scan("Account", "--keys", "accounts.settings", "--out", File.join(dir, "keyed.json"))))
    runner.run(Job.new(name: "audit-keyed", env:, ok: [0], argv: rowshape("audit", File.join(dir, "keyed.json"))))
    audit = File.read("#{runner.record("audit")["runs"].last["log"]}.out")
    keyed = File.read("#{runner.record("audit-keyed")["runs"].last["log"]}.out").lines.grep(/\Akeys /)
    slugs = ActiveRecord::Base.with_connection { _1.select_values("SELECT slug FROM tenants") }
    needles = PLANTED + slugs
    files = Dir[File.join(dir, "*.{json,txt}")] + Dir[File.join(dir, "logs", "*.out")].reject { _1.include?("results") }
    hits = files.sort.filter_map do |path|
      text = File.read(path)
      found = needles.select { text.include?(_1) }
      "#{File.basename(path)}: #{found.first(6).join(", ")}#{" and #{found.size - 6} more" if found.size > 6}" unless found.empty?
    end
    ["audit of merged.json, #{audit.lines.size} lines:", audit, "audit of keyed.json, its keys line cut to 300 characters:", *keyed.map { _1[0, 300] },
      "files that hold a planted value (#{files.size} searched):", *(hits.empty? ? ["none"] : hits)].join("\n")
  end
end

module Loop
  module_function

  SUITE = "Dir[#{File.join(APP, "test", "*_test.rb").inspect}].sort.each { require _1 }"
  DECIDED = File.join(APP, "test", "rowshape", "decided.txt")
  KINDS = {"feature" => /\A\S+ feature /, "candidate pair" => /\A\S+ candidate pair /, "row" => /\A\S+ row /, "error" => /\A\S+ error /,
           "sample" => /\A\S+ sample /, "stale" => /\Astale /, "decided" => /\A\d+ decided\z/}.freeze

  def kinds(lines) = lines.group_by { |line| KINDS.find { _2.match?(line) }&.first || "difference" }.transform_values(&:size)

  # Where each line of the answer key is in a run of gaps: a feature or a
  # pair it prints, a pair one it prints echoes, or nowhere.
  def found(line, printed, echoes)
    shown = ->(key) { printed.any? { _1 == key || _1.start_with?("#{key} rows=") } }
    return "printed" if shown.(line)
    return "echo of: #{echoes[line]}" if echoes[line] && shown.(echoes[line])

    "missing"
  end

  # Each pair of gaps PROD TEST by the line that gaps prints for its rows.
  def echoes(prod, test)
    prod, test = Rowshape.load(prod), Rowshape.load(test)
    prod.tables.each_with_object({}) do |(name, census), map|
      other = test.tables[name] or next
      gap = census.gap(other)
      gap.grouped(false).each do |group|
        shown = gap.key(census.simplest(group))
        group.each { map[gap.key(_1)] = shown }
      end
    end
  end

  def grade(printed, echoes)
    counts = ActiveRecord::Base.with_connection { AnswerKey.counts(_1) }
    counts.flat_map do |kind, rows|
      lines = kind.lines.empty? ? [["(no line: #{kind.compare.join(", ")} in compare)", "-"]] : kind.lines.map { [_1, found(_1, printed, echoes)] }
      lines.map { |line, where| [kind.name, rows, line, where] }
    end
  end

  # Step 3: the suite with the recorder, gaps against it, the answer key
  # against gaps, a sample of 1 in 100, and the gaps a team decided.
  def step3(runner, env)
    dir = runner.dir
    suite = File.join(dir, "suite")
    FileUtils.mkdir_p(File.join(suite, "tmp"))
    FileUtils.cp(File.join(dir, "merged.json"), File.join(suite, "tmp", "prod.json")) unless runner.done?("suite")
    runner.run(Job.new(name: "suite", chdir: suite, ok: [0], env: env.merge("BILLING_TEST_DATABASE" => "billing_test"),
      argv: [RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", SUITE]))
    test = File.join(suite, "tmp", "test.json")
    sample = File.join(dir, "sample.json")
    runner.run(Job.new(name: "gaps", env:, argv: rowshape("gaps", File.join(dir, "merged.json"), test)),
      Job.new(name: "gaps-all", env:, argv: rowshape("gaps", "--all", File.join(dir, "merged.json"), test)),
      Job.new(name: "scan-sample", env:, argv: scan("--all", "--table", "legacy_charges", "--except", APART, "--sample", "100", "--resume", "--progress", "--out", sample)))
    runner.run(Job.new(name: "gaps-sample", env:, argv: rowshape("gaps", sample, test)))
    runner.run(Job.new(name: "gaps-decided", env:, argv: rowshape("gaps", File.join(dir, "merged.json"), test, "--decided", DECIDED))) if File.exist?(DECIDED)

    out = ->(name) { File.readlines("#{runner.record(name)["runs"].last["log"]}.out", chomp: true) }
    printed, all = out.("gaps"), out.("gaps-all")
    FileUtils.cp("#{runner.record("gaps")["runs"].last["log"]}.out", File.join(dir, "gaps.txt"))
    suite_log = File.read("#{runner.record("suite")["runs"].last["log"]}.out")[/^\d+ runs, .*$/]
    graded = grade(printed, echoes(File.join(dir, "merged.json"), test))
    sampled = grade(out.("gaps-sample"), echoes(sample, test))
    rows = graded.zip(sampled).map { |(name, count, line, where), (*, at)| [name, count, line, where, at] }
    report = [format("suite: %s, %.1f s with the recorder", suite_log, seconds(runner.record("suite"))),
      "gaps: #{printed.size} lines #{kinds(printed)}; --all: #{all.size} lines #{kinds(all)}",
      "sample of 1 in 100: #{format("%.1f", seconds(runner.record("scan-sample")))} s; its gaps: #{out.("gaps-sample").size} lines #{kinds(out.("gaps-sample"))}",
      table(rows, %w[kind rows line whole sample])]
    if runner.done?("gaps-decided")
      decided = out.("gaps-decided")
      FileUtils.cp("#{runner.record("gaps-decided")["runs"].last["log"]}.out", File.join(dir, "gaps-decided.txt"))
      report << "gaps --decided: #{decided.size} lines #{kinds(decided)}, exit #{runner.record("gaps-decided")["runs"].last["exit"]}"
    end
    report.join("\n\n")
  end

  # Step 4: the tests of test/planted/, each of which plants the row of a
  # gap line, run apart from the suite the recorder records.
  def step4(runner, env)
    planted = Dir[File.join(APP, "test", "planted", "*_test.rb")].sort
    return "no test/planted/" if planted.empty?

    runner.run(Job.new(name: "planted", chdir: File.join(runner.dir, "suite"), env: env.merge("BILLING_TEST_DATABASE" => "billing_test"),
      argv: [RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", "#{planted.inspect}.each { require _1 }"]))
    File.read("#{runner.record("planted")["runs"].last["log"]}.out")
  end

  # Step 5: the verdicts of today's code and of the stricter code on the
  # whole copy, each in key ranges at once and merged, then compare.
  def step5(runner, env)
    dir = runner.dir
    schemas = {"base" => [APP, "billing_schema_base", 'require "./app/billing"; Billing.connect(ARGV[0]); Billing.create_schema'],
               "head" => [APP, "billing_schema_head", 'require "./app/billing"; require "./app/stricter"; Billing.stricter_schema!(ARGV[0])']}
    runner.run(*schemas.map { |side, (chdir, database, code)| Job.new(name: "schema-#{side}", chdir:, env:, ok: [0], argv: [RbConfig.ruby, "-e", code, database]) })
    cuts = cuts(PARTS)
    sides = {"base" => APP, "head" => STRICTER}
    sides.each do |side, chdir|
      side_env = env.merge("BILLING_SCHEMA" => schemas.fetch(side)[1])
      parts = (1..PARTS).map do |part|
        Job.new(name: "verdicts-#{side}-#{part}", chdir:, env: side_env,
          argv: rowshape("verdicts", "--all", "--table", "legacy_charges", "--except", APART, "--resume", "--progress", *bounds(cuts, part), "--out", File.join(dir, "#{side}-#{part}.json")))
      end
      apart = Job.new(name: "verdicts-#{side}-apart", chdir:, env: side_env, argv: rowshape("verdicts", "ApiToken", "--resume", "--out", File.join(dir, "#{side}-apart.json")))
      runner.run(*parts, apart)
      files = [*(1..PARTS).map { File.join(dir, "#{side}-#{_1}.json") }, File.join(dir, "#{side}-apart.json")]
      runner.run(Job.new(name: "merge-#{side}", env:, argv: rowshape("merge", *files, "--out", File.join(dir, "#{side}.json"))))
    end
    base, head = File.join(dir, "base.json"), File.join(dir, "head.json")
    declared = File.join(APP, "declared.md")
    runner.run(Job.new(name: "compare", env:, argv: rowshape("compare", base, head)),
      *([Job.new(name: "compare-declared", env:, argv: rowshape("compare", base, head, "--declared", declared))] if File.exist?(declared)))

    rows = sides.keys.map do |side|
      wall = (1..PARTS).map { seconds(runner.record("verdicts-#{side}-#{_1}")) }.max
      kept = Dir[File.join(dir, "#{side}-*.json.rows")].sum { File.size(_1) }
      [side, format("%.1f", wall), (1..PARTS).map { peak_mb(runner.record("verdicts-#{side}-#{_1}")) }.max, size_kb(File.join(dir, "#{side}.json")), (kept / 1024.0).round,
        Dir[File.join(dir, "#{side}-*.json.rows")].sum { File.foreach(_1).count }]
    end
    out = ->(name) { File.read("#{runner.record(name)["runs"].last["log"]}.out") }
    FileUtils.cp("#{runner.record("compare")["runs"].last["log"]}.out", File.join(dir, "compare.txt"))
    report = [table(rows, %w[side seconds peak_MB file_kB rows_kB rows_lines]), "compare:", out.("compare")]
    report += ["compare --declared:", out.("compare-declared")] if runner.done?("compare-declared")
    report.join("\n")
  end

  COMBOS = {
    "rule children parents" => [], "rule children no-parents" => ["--no-parents"], "rule no-children parents" => ["--no-children"],
    "no-rule children parents" => ["--no-rule"], "no-rule no-children parents" => ["--no-rule", "--no-children"],
    "no-rule no-children no-parents" => ["--no-rule", "--no-children", "--no-parents"]
  }.freeze

  # Step 6: rows per second of each combination of the rule, children,
  # and parents, one at a time, on the invoices and line items whose key
  # is below SLICE.
  SLICE = 200_000

  def step6(runner, env)
    COMBOS.each do |combo, flags|
      runner.run(Job.new(name: "speed-#{combo.tr(" ", "-")}", env:, argv: scan("Invoice", "LineItem", "--to", SLICE.to_s, *flags, "--out", File.join(runner.dir, "speed.json"))))
    end
    rows = COMBOS.keys.map do |combo|
      entry = runner.record("speed-#{combo.tr(" ", "-")}")
      read = File.read("#{entry["runs"].last["log"]}.out").scan(/ rows=(\d+)/).flatten.sum(&:to_i)
      [combo, read, format("%.1f", seconds(entry)), (read / seconds(entry)).round, peak_mb(entry)]
    end
    "Invoice and LineItem below #{SLICE}, one run each, boot included\n" + table(rows, %w[combination rows seconds rows/s peak_MB])
  end
end

if $PROGRAM_NAME == __FILE__
  options = {database: "billing_copy", dir: File.join(Loop::ROOT, "bench/tmp/billing"), steps: [1, 2, 3, 4, 5, 6], budget: nil}
  OptionParser.new do |parser|
    parser.on("--database NAME") { options[:database] = _1 }
    parser.on("--dir DIR") { options[:dir] = File.expand_path(_1) }
    parser.on("--steps LIST", Array) { |list| options[:steps] = list.map { Integer(_1) } }
    parser.on("--budget SECONDS", Float) { options[:budget] = _1 }
  end.parse!
  Billing.establish(options[:database])
  runner = Loop::Runner.new(options[:dir], options[:budget])
  env = {"BILLING_DATABASE" => options[:database]}
  puts "ruby #{RUBY_VERSION}, postgres #{ActiveRecord::Base.with_connection { _1.select_value("SHOW server_version") }}, #{Etc.nprocessors} cpus, load #{File.read("/proc/loadavg").split.first(3).join(" ")}"
  puts "database #{options[:database]}: #{ActiveRecord::Base.with_connection { _1.select_value("SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = current_database()") }}"
  begin
    options[:steps].each do |step|
      report = Loop.public_send(:"step#{step}", runner, env)
      File.write(File.join(options[:dir], "step-#{step}.txt"), report)
      puts "", "## step #{step}", "", report
    end
  rescue Loop::Stopped
    warn "stopped at the budget: run the same command to go on"
    exit 3
  end
end
