# frozen_string_literal: true

# Times `rowshape merge` on shape files of the scan benchmark's library
# database: the two halves of the copy, read with --to and --from at the
# middle member, and 100 files the size of the whole copy's. It prints the
# median seconds, the peak and anonymous memory of each, and checks the
# work: the merge of the halves must hold the shapes of the whole copy's
# file, no count above that file's, and the merge of the 100 must hold
# each count of the whole 100 times over.
#
#   bundle exec ruby bench/merge.rb [--members N] [--loans N] [--seed N] [--runs N] [--files N]
#
# The 100 are copies of one file under other names: they cost a merge what
# 100 parts each holding every shape of the copy would, which is the most
# a part can hold.
require "fileutils"
require "json"
require "open3"
require "optparse"
require "rbconfig"
require_relative "library_copy"
require_relative "../lib/rowshape"

ROOT = File.expand_path("..", __dir__)
APP = File.join(ROOT, "test/fixtures/library")
TMP = File.join(__dir__, "tmp")
PEAK = File.join(__dir__, "peak.rb")
EXE = File.join(ROOT, "exe/rowshape")

options = {members: 200_000, loans: 600_000, seed: 1, runs: 5, files: 100}
OptionParser.new do |parser|
  parser.on("--members N", Integer) { options[:members] = _1 }
  parser.on("--loans N", Integer) { options[:loans] = _1 }
  parser.on("--seed N", Integer) { options[:seed] = _1 }
  parser.on("--runs N", Integer) { options[:runs] = _1 }
  parser.on("--files N", Integer) { options[:files] = _1 }
end.parse!

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def median(values) = values.sort[values.size / 2]

def rowshape(*args, database: nil)
  peak = File.join(TMP, "merge.peak")
  FileUtils.rm_f(peak)
  env = {"ROWSHAPE_BENCH_PEAK" => peak}
  env["LIBRARY_DATABASE"] = database if database
  started = clock
  out, err, status = Open3.capture3(env, RbConfig.ruby, "-r", PEAK, EXE, *args, chdir: APP)
  abort "rowshape #{args.join(" ")} failed: #{err}" unless status.success?
  kb = File.exist?(peak) ? File.read(peak).split.map(&:to_i) : [0, 0]
  {seconds: clock - started, out:, peak_mb: kb.first / 1024.0, anon_mb: kb.last / 1024.0}
end

database = LibraryCopy.path(TMP, members: options[:members], loans: options[:loans], seed: options[:seed])
label = "library-#{options[:members]}-#{options[:loans]}-#{options[:seed]}"
whole, low, high = %w[whole low high].map { File.join(TMP, "#{label}-#{_1}.json") }
middle = options[:members] / 2 + 1
rowshape("scan", "Member", "Loan", "--out", whole, database:) unless File.exist?(whole)
rowshape("scan", "Member", "Loan", "--to", middle.to_s, "--out", low, database:) unless File.exist?(low)
rowshape("scan", "Member", "Loan", "--from", middle.to_s, "--out", high, database:) unless File.exist?(high)
copies = File.join(TMP, "#{label}-copies")
FileUtils.mkdir_p(copies)
parts = options[:files].times.map { |at| File.join(copies, "#{at}.json").tap { FileUtils.cp(whole, _1) unless File.exist?(_1) } }

load_average = File.exist?("/proc/loadavg") ? File.read("/proc/loadavg").split.first(3).join(" ") : "n/a"
puts "ruby #{RUBY_VERSION}, #{Etc.nprocessors} cpus, load #{load_average}"
puts "database #{database}, cut at member #{middle}"
size = ->(path) { "#{File.size(path)} bytes, #{Rowshape.load(path).tables.values.sum { _1.counts.size }} shapes" }
puts "whole #{size.(whole)}; low #{size.(low)}; high #{size.(high)}"

runs = {"2 halves" => [low, high], "#{options[:files]} copies" => parts}
results = Hash.new { |hash, key| hash[key] = [] }
options[:runs].times do |run|
  runs.each do |name, paths|
    result = rowshape("merge", *paths, "--out", File.join(TMP, "#{label}-merged-#{name.tr(" ", "-")}.json"))
    results[name] << result
    printf("run %d %-12s %6.2f s peak %4.0f MB anon %4.0f MB\n", run + 1, name, result[:seconds], result[:peak_mb], result[:anon_mb])
    $stdout.flush
  end
end

# The halves hold every shape of the whole, and no count above its own.
one = Rowshape.load(whole)
halves = Rowshape.load(File.join(TMP, "#{label}-merged-2-halves.json"))
lower = one.tables.sum do |name, census|
  merged = halves.table(name).counts
  abort "the halves of #{name} hold other shapes" unless merged.keys.sort_by(&:key) == census.counts.keys.sort_by(&:key)
  census.counts.count do |shape, count|
    abort "the halves of #{name} count #{shape.key} above the whole" if merged.fetch(shape) > count
    merged.fetch(shape) < count
  end
end
many = Rowshape.load(File.join(TMP, "#{label}-merged-#{options[:files]}-copies.json"))
one.tables.each do |name, census|
  census.counts.each { |shape, count| abort "#{options[:files]} copies of #{name} do not add up" unless many.table(name).counts.fetch(shape) == count * options[:files] }
end

puts
results.each do |name, list|
  seconds = list.map { _1[:seconds] }
  printf("%-12s median %6.2f s (%.2f to %.2f), peak %4.0f MB, anon %4.0f MB\n", name, median(seconds), seconds.min, seconds.max, list.map { _1[:peak_mb] }.max, list.map { _1[:anon_mb] }.max)
end
puts "2 halves: every shape of the whole, #{lower} counts below the whole's by its band, none above; #{options[:files]} copies: every count #{options[:files]} times the whole's"
