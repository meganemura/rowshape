# frozen_string_literal: true

# Counts how many times a failing property over Rowshape::Hegel.rows runs
# its body, and the seconds until hegeltest reports the failure: the
# instrument for the generator's speed. The properties are the README's,
# on the library app's copy:
#
#   days     plants a member of each shape with as many loans as its row
#            says, and fails on the loan returned before it was borrowed.
#   initial  reads a member's initial, and fails on the empty name. It
#            builds its generator inside the body, as the README's first
#            example does.
#
#   bundle exec ruby bench/property.rb [--property days|initial] [--seeds 1..10] [--base REV]
#
# Each seed runs derandomized, so its runs are the same on every machine and
# only its seconds vary. --base REV runs the lib/ of a git revision too,
# seed for seed in turn with this checkout's.
require "fileutils"
require "json"
require "minitest"
require "open3"
require "optparse"
require "rbconfig"
require "stringio"

options = {property: "days", seeds: 1..10, base: nil, worker: nil, seed: nil}
OptionParser.new do |parser|
  parser.on("--property NAME", %w[days initial]) { options[:property] = _1 }
  parser.on("--seeds RANGE", /\A\d+\.\.\d+\z/) { options[:seeds] = Range.new(*_1.split("..").map { |n| Integer(n) }) }
  parser.on("--base REV") { options[:base] = _1 }
  parser.on("--worker LIB") { options[:worker] = _1 }
  parser.on("--seed N", Integer) { options[:seed] = _1 }
end.parse!

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# The assertions the README's tests make, outside a Minitest run.
class Checks
  include Minitest::Assertions

  attr_accessor :assertions

  def initialize
    @assertions = 0
  end
end

# One property on one seed, with the rowshape in +lib+, in this process.
# The fixture app is this checkout's, so both sides draw from one copy.
def work(lib, property, seed)
  $LOAD_PATH.unshift(lib)
  require "active_record"
  require "rowshape/hegel"
  require_relative "../test/fixtures/library/library"
  abort "loaded #{$LOADED_FEATURES.grep(%r{/rowshape/hegel\.rb\z}).first}, not #{lib}" unless $LOADED_FEATURES.include?(File.join(lib, "rowshape/hegel.rb"))

  ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
  ActiveRecord::Base.logger = nil
  Library.create_schema
  Library.today!
  Library.legacy!
  prod = Rowshape.scan([Member, Loan])
  Member.delete_all
  Loan.delete_all

  checks = Checks.new
  runs = 0
  failed_at = nil
  body = case property
  when "days"
    members = Rowshape::Hegel.rows(prod.table("members"))
    loans = Rowshape::Hegel.rows(prod.table("loans"))
    lambda do |tc|
      row = tc.draw(members)
      Member.transaction do
        member = Rowshape.plant(Member, row)
        row.children.fetch("loans").times do
          loan = tc.draw(loans)
          Rowshape.plant(Loan, loan.merge("member_id" => member.id))
        end
        checks.assert_operator member.days_borrowed, :>=, 0
        raise ActiveRecord::Rollback
      end
    end
  else
    census = prod.table("members")
    lambda do |tc|
      row = tc.draw(Rowshape::Hegel.rows(census))
      checks.assert Member.instantiate(row).name[0]&.upcase
    end
  end

  output = StringIO.new
  started = clock
  message = begin
    Hegel.test(output:, seed:, derandomize: true) do |tc|
      runs += 1
      body.call(tc)
    rescue Hegel::StopTest, Hegel::AssumeFailed
      raise
    rescue Exception # rubocop:disable Lint/RescueException
      failed_at ||= runs
      raise
    end
    "passed"
  rescue Exception => e # rubocop:disable Lint/RescueException
    e.message.lines.first.chomp
  end
  {runs:, failed_at:, seconds: clock - started, message:, report: output.string.lines.grep(/\A  \S+ = /).map(&:strip)}
end

if options[:worker]
  puts JSON.generate(work(options[:worker], options[:property], options.fetch(:seed)))
  exit
end

root = File.expand_path("..", __dir__)
sides = {"head" => File.join(root, "lib")}
if options[:base]
  sha, status = Open3.capture2("git", "-C", root, "rev-parse", "--verify", "#{options[:base]}^{commit}")
  abort "no revision #{options[:base]}" unless status.success?
  dir = File.join(__dir__, "tmp", "rev-#{sha.strip[0, 12]}")
  unless File.exist?(File.join(dir, "lib/rowshape/hegel.rb"))
    FileUtils.mkdir_p(dir)
    archive, = Open3.capture2("git", "-C", root, "archive", "--format=tar", sha.strip, "lib", "exe", binmode: true)
    Open3.capture2("tar", "-x", "-C", dir, stdin_data: archive, binmode: true)
  end
  sides = {"base" => File.join(dir, "lib"), **sides}
end

puts "ruby #{RUBY_VERSION}, property #{options[:property]}, seeds #{options[:seeds]}, sides #{sides.map { |name, lib| "#{name}=#{lib}" }.join(" ")}"
results = Hash.new { |hash, key| hash[key] = [] }
options[:seeds].each do |seed|
  sides.each do |side, lib|
    out, err, status = Open3.capture3(RbConfig.ruby, __FILE__, "--worker", lib, "--property", options[:property], "--seed", seed.to_s)
    abort "#{side} seed #{seed} failed:\n#{err}" unless status.success?
    result = JSON.parse(out, symbolize_names: true)
    results[side] << result
    printf("seed %2d %-4s %5d runs (first failure at %s) %7.2f s  %s\n", seed, side, result[:runs], result[:failed_at] || "-", result[:seconds], result[:message])
    result[:report].each { puts "        #{_1}" }
    $stdout.flush
  end
end

def median(values) = values.sort[values.size / 2]

puts
sides.each_key do |side|
  runs = results[side].map { _1[:runs] }
  seconds = results[side].map { _1[:seconds] }
  found = results[side].count { _1[:failed_at] }
  printf("%-4s runs median %d (range %d to %d), seconds median %.2f (range %.2f to %.2f), failure found on %d of %d seeds\n",
    side, median(runs), runs.min, runs.max, median(seconds), seconds.min, seconds.max, found, runs.size)
end
