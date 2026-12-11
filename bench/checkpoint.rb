# frozen_string_literal: true

# Times what keeping a scan's place costs, on the library database of the
# scan benchmark: the scan of members and loans with no checkpoint, with a
# place kept at most once a second for each table (the default of
# --resume), and with a place kept after every batch, in turn, in one
# process, so each sees the same noise and none pays for loading the app.
# It also times one keep of the loans table's place alone, and prints its
# size. Every scan must write the same file.
#
#   bundle exec ruby bench/checkpoint.rb [--members N] [--loans N] [--seed N] [--runs N] [--rule]
#
# The rule is off by default: the scan is fastest then, so a place costs
# the most of it there.
require "optparse"
require "tmpdir"
require_relative "library_copy"
require_relative "../lib/rowshape"
require_relative "../test/fixtures/library/library"

options = {members: 200_000, loans: 600_000, seed: 1, runs: 5, rule: false}
OptionParser.new do |parser|
  parser.on("--members N", Integer) { options[:members] = _1 }
  parser.on("--loans N", Integer) { options[:loans] = _1 }
  parser.on("--seed N", Integer) { options[:seed] = _1 }
  parser.on("--runs N", Integer) { options[:runs] = _1 }
  parser.on("--rule") { options[:rule] = true }
end.parse!

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def median(values) = values.sort[values.size / 2]

database = LibraryCopy.path(File.join(__dir__, "tmp"), members: options[:members], loans: options[:loans], seed: options[:seed])
# The copy as it is: Library.connect would make its tables again.
ActiveRecord::Base.establish_connection(Library.config(database))
rows = Member.count + Loan.count
load_average = File.exist?("/proc/loadavg") ? File.read("/proc/loadavg").split.first(3).join(" ") : "n/a"
puts "ruby #{RUBY_VERSION}, #{Etc.nprocessors} cpus, load #{load_average}"
puts "database #{database}: #{rows} rows, rule #{options[:rule] ? "on" : "off"}, children off, #{options[:runs]} runs each, in turn"

modes = {"none" => nil, "every 1 s" => 1.0, "every batch" => 0.0}
seconds = Hash.new { |hash, key| hash[key] = [] }
files = Hash.new { |hash, key| hash[key] = [] }
Dir.mktmpdir("rowshape-bench") do |dir|
  options[:runs].times do |run|
    modes.each do |mode, every|
      path = File.join(dir, "prod.json.checkpoint")
      FileUtils.rm_rf(path)
      checkpoint = every && Rowshape::Checkpoint.new(path, every:)
      started = clock
      file = Rowshape.scan([Member, Loan], rule: options[:rule], children: false, checkpoint:)
      seconds[mode] << (clock - started)
      files[mode] << file.to_json
      printf("run %d %-12s %6.2f s %8.0f rows/s\n", run + 1, mode, seconds[mode].last, rows / seconds[mode].last)
      $stdout.flush
    end
  end

  # One keep of the loans table's place, as the scan's last batch keeps it.
  path = File.join(dir, "keep.checkpoint")
  checkpoint = Rowshape::Checkpoint.new(path, every: 0.0)
  census = Rowshape.scan([Loan], rule: options[:rule], children: false).table("loans")
  counts = census.counts.to_h { |shape, count| [shape.features.map(&:klass), count] }
  scan = {"features" => census.counts.keys.first.features.map(&:column)}
  place = Rowshape::Checkpoint::Place.new(last: [rows], read: rows, done: false, counts:, written: nil, constraints: nil)
  keeps = 200
  started = clock
  keeps.times { checkpoint.keep("loans", scan, place) }
  each = (clock - started) / keeps
  puts
  printf("one keep of loans: %d shapes, %d bytes, %.2f ms\n", counts.size, File.size(File.join(path, "loans.json")), each * 1000)
  printf("every batch of %d rows keeps once per %d rows: %d keeps for this copy\n", Rowshape::Source::ActiveRecord::BATCH, Rowshape::Source::ActiveRecord::BATCH, (rows / Rowshape::Source::ActiveRecord::BATCH.to_f).ceil)
end

puts
none = median(seconds.fetch("none"))
modes.each_key do |mode|
  same = files[mode].uniq == files["none"].uniq && files[mode].uniq.size == 1
  printf("%-12s median %6.2f s (%.2f to %.2f), %+.1f%% against none, file %s\n", mode, median(seconds[mode]), seconds[mode].min, seconds[mode].max, (median(seconds[mode]) / none - 1) * 100, same ? "same" : "DIFFERS")
end
exit(modes.keys.all? { files[_1].uniq == files["none"].uniq } ? 0 : 1)
