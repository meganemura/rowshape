# frozen_string_literal: true

# Times what the recorder costs a test suite: the library app's suite
# helper, with and without the README's recorder lines, running a suite of
# small tests that each make a member and a loan and roll them back. It
# prints the median seconds of the whole run, as a person waits for it, and
# of the tests alone, as Minitest reports them, and the cost of each test.
#
#   bundle exec ruby bench/recorder.rb [--tests N] [--runs N] [--workers N]
#
# The runs alternate, with and without, so both see the same noise. It
# checks the work: each run must pass, the run without the recorder must
# write no file, and the file of the run with it must hold a shape of
# members that the test database, which holds the seeds alone once the
# tests roll back, does not.
require "fileutils"
require "open3"
require "optparse"
require "rbconfig"
require "active_record"
require_relative "../lib/rowshape"
require_relative "../test/fixtures/library/library"

ROOT = File.expand_path("..", __dir__)
SUITE = File.join(ROOT, "test/fixtures/library/suite")
WORK = File.join(__dir__, "tmp/recorder")

options = {tests: 300, runs: 5, workers: 1}
OptionParser.new do |parser|
  parser.on("--tests N", Integer) { options[:tests] = _1 }
  parser.on("--runs N", Integer) { options[:runs] = _1 }
  parser.on("--workers N", Integer) { options[:workers] = _1 }
end.parse!

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def median(values) = values.sort[values.size / 2]

FileUtils.rm_rf(WORK)
FileUtils.mkdir_p(File.join(WORK, "tmp"))
Library.connect(Library.database("bench_prod", dir: WORK))
Library.today!
Library.legacy!
Rowshape.scan([Member, Loan]).write(File.join(WORK, "tmp/prod.json"))
ActiveRecord::Base.remove_connection

# One file per side: the app's helper alone, or with the recorder's lines.
{"without" => "app_helper", "with" => "test_helper"}.each do |side, helper|
  File.write(File.join(WORK, "#{side}_test.rb"), <<~RUBY)
    require #{File.join(SUITE, helper).inspect}

    class SmallTest < ActiveSupport::TestCase
      #{options[:tests]}.times do |i|
        define_method("test_\#{i}") do
          member = Member.create!(name: "Member \#{i}", plan: i.even? ? "basic" : "plus")
          member.loans.create!(title: "Book \#{i}")
          assert_equal 1, member.loans.count
        end
      end
    end
  RUBY
end

env = {"LIBRARY_DIR" => WORK, "LIBRARY_WORKERS" => options[:workers].to_s}
times = {"without" => [], "with" => []}
options[:runs].times do
  times.each_key do |side|
    out_file = File.join(WORK, "tmp/test.json")
    FileUtils.rm_f(out_file)
    started = clock
    out, err, status = Open3.capture3(env, RbConfig.ruby, "-I", File.join(ROOT, "lib"), File.join(WORK, "#{side}_test.rb"), chdir: WORK)
    wall = clock - started
    abort "the #{side} run failed:\n#{out}\n#{err}" unless status.success? && out.include?("#{options[:tests]} runs")
    abort "the run without the recorder wrote #{out_file}" if side == "without" && File.exist?(out_file)
    times[side] << [wall, out[/Finished in ([\d.]+)s/, 1].to_f]
  end
end

# The last run is one with the recorder. A worker's database is the
# serial run's, with the worker's number after its name.
seeds = File.join(WORK, "tmp/seeds.json")
Library.connect(Library.database(options[:workers] > 1 ? "suite0" : "suite", dir: WORK))
Rowshape.scan([Member, Loan]).write(seeds)
ActiveRecord::Base.remove_connection
made = Rowshape.load(File.join(WORK, "tmp/test.json")).table("members").counts.keys - Rowshape.load(seeds).table("members").counts.keys
abort "the recorded file holds no shape of members the tests made" if made.empty?

puts "#{options[:tests]} tests, #{options[:workers]} worker(s), median of #{options[:runs]} runs, on #{RUBY_DESCRIPTION[/\A\S+ \S+/]} and #{Library::DATABASE}"
times.each do |side, runs|
  puts format("%-8s wall %.2fs  tests %.2fs", side, median(runs.map(&:first)), median(runs.map(&:last)))
end
cost = median(times["with"].map(&:last)) - median(times["without"].map(&:last))
puts format("cost     %.2fs of tests, %.1f ms a test", cost, cost * 1000 / options[:tests])
