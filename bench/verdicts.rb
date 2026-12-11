# frozen_string_literal: true

# Times what rowshape verdicts adds to a scan, on the library copy
# bench/scan.rb reads, with the library's stricter rules
# (test/fixtures/library/stricter.rb) and their schema:
#
# 1. The rule with a uniqueness validator, before and after the scan kept
#    it from querying: `rowshape scan Member --no-children --no-parents`
#    on the members of a key range, by the code of --base REV and by this
#    checkout's, in turn. Before, each member asked the table whether
#    another held its value. The stricter Member's name is one of 1,588
#    names in the default copy, so that query stops at an early match.
#    A validator on created_at, which no two members share and no index
#    covers, reads the whole table for each member, as one on a column
#    of unique values does in a real app. The time of the same command
#    on no rows, the boot, is taken off the base's before its time a row.
#    Both sides must write the same shapes.
# 2. Each constraint the stricter rules and schema add, counted alone
#    against the whole copy, and a uniqueness validator SQL counts, with
#    a scope and with conditions.
# 3. `rowshape verdicts Member Loan` whole, beside the scan of the rule
#    alone.
#
#   bundle exec ruby bench/verdicts.rb [--members N] [--loans N] [--seed N] [--runs N] [--part N] [--base REV]
require "etc"
require "fileutils"
require "json"
require "open3"
require "optparse"
require "rbconfig"
require_relative "library_copy"

ROOT = File.expand_path("..", __dir__)
LIBRARY = File.join(ROOT, "test/fixtures/library")
STRICTER = File.join(LIBRARY, "stricter")
TMP = File.join(__dir__, "tmp")

options = {members: 200_000, loans: 600_000, seed: 1, runs: 3, part: 1000, base: "5cdf32d"}
OptionParser.new do |parser|
  parser.on("--members N", Integer) { options[:members] = _1 }
  parser.on("--loans N", Integer) { options[:loans] = _1 }
  parser.on("--seed N", Integer) { options[:seed] = _1 }
  parser.on("--runs N", Integer) { options[:runs] = _1 }
  parser.on("--part N", Integer) { options[:part] = _1 }
  parser.on("--base REV") { options[:base] = _1 }
end.parse!

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def median(values) = values.sort[values.size / 2]

# The lib/ and exe/ of +rev+, unpacked once beside the benchmark's other
# files, as bench/scan.rb unpacks them.
def checkout(rev)
  sha = Open3.capture2("git", "-C", ROOT, "rev-parse", "--verify", "#{rev}^{commit}").then { |out, status| status.success? ? out.strip : abort("no revision #{rev}") }
  dir = File.join(TMP, "rev-#{sha[0, 12]}")
  return dir if File.exist?(File.join(dir, "exe/rowshape"))

  FileUtils.mkdir_p(dir)
  archive, status = Open3.capture2("git", "-C", ROOT, "archive", "--format=tar", sha, "lib", "exe", binmode: true)
  abort "git archive #{sha} failed" unless status.success?
  Open3.capture2("tar", "-x", "-C", dir, stdin_data: archive, binmode: true)
  dir
end

# Runs the rowshape of +dir+ in +app+ on the copy, and gives its seconds
# and output. A run that fails stops the benchmark.
def rowshape(dir, app, database, *args)
  started = clock
  out, err, status = Open3.capture3({"LIBRARY_DATABASE" => database}, RbConfig.ruby, File.join(dir, "exe/rowshape"), *args, chdir: app)
  abort "rowshape #{args.join(" ")} failed in #{dir}: #{err}" unless status.success?
  [clock - started, out]
end

# The shapes of a shape file, apart from the header and the constraints a
# later version writes, so files of two versions compare.
def shapes(path) = File.readlines(path).grep_v(/\A\s*"(?:version|scan|constraints)"/)

database = LibraryCopy.path(TMP, members: options[:members], loans: options[:loans], seed: options[:seed])
schema = File.join(TMP, "stricter-schema.sqlite3")
FileUtils.rm_f(schema)
_, err, status = Open3.capture3(RbConfig.ruby, "-e", 'require "active_record"; require "./catalog"; require "./stricter"; Library.stricter_schema!(ARGV.fetch(0))', schema, chdir: LIBRARY)
abort err unless status.success?
load_average = File.exist?("/proc/loadavg") ? File.read("/proc/loadavg").split.first(3).join(" ") : "n/a"
puts "ruby #{RUBY_VERSION}, sqlite #{SQLite3::SQLITE_VERSION}, #{Etc.nprocessors} cpus, load #{load_average}"
puts "database #{database}: #{options[:members]} members, #{options[:loans]} loans, seed #{options[:seed]}"

puts
part = options[:part]
# The stricter Member with one more uniqueness validator, on a column
# whose values are all distinct, in an app of its own beside the copy.
unique = File.join(TMP, "unique-created-at")
FileUtils.mkdir_p(File.join(unique, "config"))
File.write(File.join(unique, "config/environment.rb"), <<~ENVIRONMENT)
  require #{File.join(STRICTER, "config/environment").inspect}
  Member.validates :created_at, uniqueness: true
ENVIRONMENT
cases = {"name (shared)" => [STRICTER, part], "created_at (unique)" => [unique, [part / 10, 1].max]}
puts "1. the rule of the stricter Member, by the code of #{options[:base]} (base) and this checkout's (head), median of #{options[:runs]} runs"
sides = {"base" => checkout(options[:base]), "head" => ROOT}
cases.each do |validated, (app, rows)|
  seconds = Hash.new { |hash, key| hash[key] = [] }
  options[:runs].times do
    sides.each do |side, dir|
      out = File.join(TMP, "uniqueness-#{side}.json")
      seconds["#{side} boot"] << rowshape(dir, app, database, "scan", "Member", "--no-children", "--no-parents", "--to", "1", "--out", out).first
      seconds[side] << rowshape(dir, app, database, "scan", "Member", "--no-children", "--no-parents", "--to", (rows + 1).to_s, "--out", out).first
    end
  end
  same = shapes(File.join(TMP, "uniqueness-base.json")) == shapes(File.join(TMP, "uniqueness-head.json"))
  # The head's rows take less time than the boot varies by, so only the
  # base's time a row is worked out; the scan of every member below gives
  # the head's.
  base_row = (median(seconds["base"]) - median(seconds["base boot"])) * 1000 / rows
  printf("%-20s %5d rows  base %.2f s, head %.2f s, boot %.2f s and %.2f s  base %.2f ms a row  shapes %s\n",
    validated, rows, median(seconds["base"]), median(seconds["head"]), median(seconds["base boot"]), median(seconds["head boot"]), base_row, same ? "the same" : "DIFFER")
end
whole = rowshape(ROOT, STRICTER, database, "scan", "Member", "--no-children", "--no-parents", "--out", File.join(TMP, "uniqueness-whole.json")).first
printf("head, every member: %.1f s, %.3f ms a row\n", whole, whole * 1000 / options[:members])

puts
puts "2. each constraint, counted alone on the whole copy"
counting = <<~'RUBY'
  require "./config/environment"
  require "rowshape"
  clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
  time = lambda do |pending|
    started = clock.call
    constraint = pending.call
    printf("%-40s %-22s %7.2f s\n", constraint.name, constraint.broken ? "broken=#{constraint.broken}" : "not counted (#{constraint.reason})", clock.call - started)
  end
  Rowshape::Source::ActiveRecord.with_schema({adapter: "sqlite3", database: ARGV.fetch(0)}, Member) do |schema|
    [Member, Loan].each { |model| Rowshape::Source::ActiveRecord.constraints(model, schema:).each(&time) }
  end
  # A uniqueness validator SQL counts: the stricter one is on a name that
  # normalizes changes, which no SQL follows.
  plain = Class.new(ActiveRecord::Base) do
    self.table_name = "members"
    def self.model_name = ActiveModel::Name.new(self, nil, "Member")
  end
  plain.validates :name, uniqueness: {case_sensitive: false}
  plain.validates :name, uniqueness: {scope: :plan}
  plain.validates :name, uniqueness: {conditions: -> { where(status: "active") }}
  Rowshape::Source::ActiveRecord.constraints(plain).each(&time)
RUBY
out, err, status = Open3.capture3({"LIBRARY_DATABASE" => database}, RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", counting, schema, chdir: STRICTER)
abort err unless status.success?
puts out

puts
puts "3. rowshape verdicts Member Loan, beside the scan of the rule alone"
verdicts, printed = rowshape(ROOT, STRICTER, database, "verdicts", "Member", "Loan", "--schema-from", "sqlite3:#{schema}", "--out", File.join(TMP, "verdicts.json"))
rule = rowshape(ROOT, STRICTER, database, "scan", "Member", "Loan", "--no-children", "--no-parents", "--out", File.join(TMP, "rule.json")).first
printf("verdicts %6.1f s\nscan     %6.1f s (--no-children --no-parents)\n", verdicts, rule)
puts printed
puts File.readlines(File.join(TMP, "verdicts.json")).grep(/"constraint"/)
