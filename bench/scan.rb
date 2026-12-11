# frozen_string_literal: true

# Times `rowshape scan` on a library database the size of a real copy,
# with the rule on and off, the children on and off, and the parents on
# and off where they cost the most to tell, and prints rows per
# second, peak memory, and the anonymous memory left at exit for each. It
# also checks the work: every run must exit 0, read every row, and write the
# same shape file, byte for byte, as the scan that bench/shapes.sha256
# recorded for the same database.
#
#   bundle exec ruby bench/scan.rb [--members N] [--loans N] [--seed N] [--runs N]
#                                  [--only "rule children parents"]... [--base REV] [--record]
#
# --base REV times the lib/ and exe/ of a git revision too, run for run in
# turn with this checkout's, so both sides see the same noise on a shared
# machine, and compares their shape files. --record writes the digests of
# this checkout's shape files into bench/shapes.sha256.
require "digest"
require "etc"
require "fileutils"
require "open3"
require "optparse"
require "rbconfig"
require_relative "library_copy"

ROOT = File.expand_path("..", __dir__)
APP = File.join(ROOT, "test/fixtures/library")
TMP = File.join(__dir__, "tmp")
PEAK = File.join(__dir__, "peak.rb")
DIGESTS = File.join(__dir__, "shapes.sha256")
# The parents are off in two combinations, each beside one with them on:
# the scan as it runs by default, and the scan with nothing else on, where
# the parents' share of the time is the largest.
COMBOS = {
  "rule children parents" => [],
  "rule children no-parents" => ["--no-parents"],
  "rule no-children parents" => ["--no-children"],
  "no-rule children parents" => ["--no-rule"],
  "no-rule no-children parents" => ["--no-rule", "--no-children"],
  "no-rule no-children no-parents" => ["--no-rule", "--no-children", "--no-parents"]
}.freeze

options = {members: 200_000, loans: 600_000, seed: 1, runs: 5, only: [], base: nil, record: false}
OptionParser.new do |parser|
  parser.on("--members N", Integer) { options[:members] = _1 }
  parser.on("--loans N", Integer) { options[:loans] = _1 }
  parser.on("--seed N", Integer) { options[:seed] = _1 }
  parser.on("--runs N", Integer) { options[:runs] = _1 }
  parser.on("--only COMBO", COMBOS.keys) { options[:only] << _1 }
  parser.on("--base REV") { options[:base] = _1 }
  parser.on("--record") { options[:record] = true }
end.parse!
combos = options[:only].empty? ? COMBOS.keys : options[:only]

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def median(values) = values.sort[values.size / 2]

# The lib/ and exe/ of +rev+, unpacked once beside the benchmark's other
# files. The executable requires its library by relative path, so it runs
# the revision's code whatever this checkout's bundle puts on the load path.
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

def scan(dir, flags, database, out)
  peak = "#{out}.peak"
  FileUtils.rm_f([out, peak])
  env = {"LIBRARY_DATABASE" => database, "ROWSHAPE_BENCH_PEAK" => peak}
  started = clock
  stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-r", PEAK, File.join(dir, "exe/rowshape"), "scan", "Member", "Loan", "--out", out, *flags, chdir: APP)
  seconds = clock - started
  {
    seconds:, ok: status.success?, error: stderr,
    rows: stdout.scan(/rows=(\d+)/).sum { _1.first.to_i },
    peak_mb: File.exist?(peak) ? File.read(peak).split.first.to_i / 1024.0 : nil,
    anon_mb: File.exist?(peak) ? File.read(peak).split.last.to_i / 1024.0 : nil,
    digest: File.exist?(out) ? Digest::SHA256.file(out).hexdigest : nil
  }
end

def recorded(options, combo)
  return unless File.exist?(DIGESTS)

  label = "members=#{options[:members]} loans=#{options[:loans]} seed=#{options[:seed]} #{combo}"
  File.readlines(DIGESTS, chomp: true).find { _1.end_with?("  #{label}") }&.split("  ")&.first
end

database = LibraryCopy.path(TMP, members: options[:members], loans: options[:loans], seed: options[:seed])
empty = LibraryCopy.path(TMP, members: 0, loans: 0, seed: options[:seed])
sides = {"head" => ROOT}
sides = {"base" => checkout(options[:base]), **sides} if options[:base]
load_average = File.exist?("/proc/loadavg") ? File.read("/proc/loadavg").split.first(3).join(" ") : "n/a"
puts "ruby #{RUBY_VERSION}, sqlite #{SQLite3::SQLITE_VERSION}, #{Etc.nprocessors} cpus, load #{load_average}"
puts "database #{database}: #{options[:members]} members, #{options[:loans]} loans, seed #{options[:seed]}"
puts "sides #{sides.map { |name, dir| "#{name}=#{dir}" }.join(" ")}, #{options[:runs]} runs each, in turn"

# Loading the app and ActiveRecord costs the same at any size, so it is
# timed apart, on a database with no rows.
boot = Hash.new { |hash, key| hash[key] = [] }
results = Hash.new { |hash, key| hash[key] = [] }
options[:runs].times do |run|
  sides.each do |side, dir|
    boot[side] << scan(dir, ["--no-children"], empty, File.join(TMP, "#{side}-empty.json")).fetch(:seconds)
  end
  combos.each do |combo|
    sides.each do |side, dir|
      result = scan(dir, COMBOS.fetch(combo), database, File.join(TMP, "#{side}-#{combo.tr(" ", "-")}.json"))
      results[[combo, side]] << result
      printf("run %d %-30s %-4s %7.1f s %8.0f rows/s peak %4.0f MB anon %4.0f MB%s\n", run + 1, combo, side, result[:seconds], result[:rows] / result[:seconds], result[:peak_mb] || 0, result[:anon_mb] || 0, result[:ok] ? "" : " FAILED #{result[:error].lines.first}")
      $stdout.flush
    end
  end
end

rows = options[:members] + options[:loans]
puts
sides.each_key { |side| printf("boot %-4s median %.2f s, range %.2f to %.2f s\n", side, median(boot[side]), boot[side].min, boot[side].max) }
puts
puts "combo                          side  rows/s median (range)       s median   peak MB (max)  anon MB (max)  shape file"
failures = 0
combos.each do |combo|
  sides.each_key do |side|
    runs = results.fetch([combo, side])
    seconds = runs.map { _1[:seconds] }
    digests = runs.map { _1[:digest] }.uniq
    expected = recorded(options, combo)
    bad = runs.count { !_1[:ok] || _1[:rows] != rows } + (digests.size == 1 ? 0 : 1)
    file = if digests.size != 1 then "differs between runs"
    elsif expected.nil? then "no recorded digest"
    elsif digests.first == expected then "same as recorded"
    else "DIFFERS from recorded"
    end
    bad += 1 if file.start_with?("DIFFERS")
    if sides.size > 1 && side == "head"
      base = results.fetch([combo, "base"]).map { _1[:digest] }.uniq
      file += base == digests ? ", same as base" : ", DIFFERS from base"
      bad += 1 unless base == digests
    end
    failures += bad
    printf("%-30s %-4s %8.0f (%.0f to %.0f) %9.1f   %6.0f (%.0f)   %6.0f (%.0f)   %s%s\n", combo, side, rows / median(seconds), rows / seconds.max, rows / seconds.min, median(seconds),
      median(runs.map { _1[:peak_mb] || 0 }), runs.map { _1[:peak_mb] || 0 }.max, median(runs.map { _1[:anon_mb] || 0 }), runs.map { _1[:anon_mb] || 0 }.max, file, bad.zero? ? "" : ", #{bad} FAILED")
  end
end

if options[:record]
  lines = File.exist?(DIGESTS) ? File.readlines(DIGESTS, chomp: true) : []
  combos.each do |combo|
    label = "members=#{options[:members]} loans=#{options[:loans]} seed=#{options[:seed]} #{combo}"
    lines.reject! { _1.end_with?("  #{label}") }
    lines << "#{results.fetch([combo, "head"]).first[:digest]}  #{label}"
  end
  File.write(DIGESTS, lines.sort_by { _1.split("  ", 2).last }.join("\n") + "\n")
  puts "recorded #{DIGESTS}"
end
exit(failures.zero? ? 0 : 1)
