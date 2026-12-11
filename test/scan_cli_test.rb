# frozen_string_literal: true

require "test_helper"
require "active_record"
require "open3"
require "tmpdir"
require "rowshape/cli"
require_relative "fixtures/library/catalog"

# Runs the real executable on a copy of the library app with its catalog:
# a scan of a part of a table.
class ScanCLITest < Minitest::Test
  EXE = File.expand_path("../exe/rowshape", __dir__)
  APP = File.expand_path("fixtures/library", __dir__)

  def setup
    @dir = Dir.mktmpdir("rowshape")
    @prod = Library.database("prod", dir: @dir)
    Library.connect(@prod)
    Catalog.create_schema
    Library.today!
    Catalog.today!
    Library.legacy!
    Catalog.legacy!
    ActiveRecord::Base.remove_connection
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def rowshape(*args, database: @prod)
    out, err, status = Open3.capture3({"LIBRARY_DATABASE" => database}, RbConfig.ruby, EXE, *args, chdir: APP)
    [out.force_encoding(Encoding::UTF_8), err.force_encoding(Encoding::UTF_8), status.exitstatus]
  end

  def path(name) = File.join(@dir, name)

  def test_a_scan_reads_the_keys_from_its_start_up_to_its_end
    assert_equal ["wrote #{path("high.json")}\nloans rows=5 shapes=5\nmembers rows=4 shapes=4\n", "", 0], rowshape("scan", "Member", "Loan", "--from", "3", "--out", path("high.json"))
    assert_equal ["wrote #{path("low.json")}\nloans rows=2 shapes=2\nmembers rows=2 shapes=2\n", "", 0], rowshape("scan", "Member", "Loan", "--to", "3", "--batch", "1", "--out", path("low.json"))
    assert_equal ["", "members.id is an integer, and x is none\n", 1], rowshape("scan", "Member", "--from", "x", "--out", path("x.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--batch", "0", "--out", path("x.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--from", "--out", path("x.json"))
  end

  # The app's environment holds no encryption key, as a copy read on a
  # machine without the app's credentials has none. The holder's class
  # needs none, and the rule, which reads the holder, gives the error.
  def test_an_encrypted_column_needs_no_key_and_the_rule_says_what_a_missing_key_raises
    assert_equal ["wrote #{path("cards.json")}\ncards rows=6 shapes=5\n", "", 0], rowshape("scan", "Card", "--out", path("cards.json"))
    assert_equal [%w[nil holder:blank,kind:inclusion], ["set", "raised ActiveRecord::Encryption::Errors::Configuration"]],
      Rowshape.load(path("cards.json")).table("cards").counts.keys.map { _1.to_h.values_at("holder", "rule") }.uniq.sort
  end

  # A sample is named on its tables when it is written, and gaps names it
  # before anything else.
  def test_a_sample_is_named_before_the_gaps
    out, err, status = rowshape("scan", "Member", "Loan", "--sample", "2", "--out", path("sample.json"))
    assert_equal ["wrote #{path("sample.json")}\nloans rows=3 shapes=3 sample=1/2\nmembers rows=2 shapes=2 sample=1/2\n", "", 0], [out, err, status]
    rowshape("scan", "Member", "Loan", "--out", path("whole.json"))
    assert_equal [<<~TEXT, "", 0], rowshape("gaps", path("sample.json"), path("whole.json"))
      loans sample 1/2 in #{path("sample.json")}: a shape few rows hold can be missing
      members sample 1/2 in #{path("sample.json")}: a shape few rows hold can be missing
    TEXT
    out, err, status = rowshape("gaps", path("whole.json"), path("sample.json"))
    assert_equal ["loans sample 1/2 in #{path("sample.json")}: a shape few rows hold can be missing", "", 1], [out.lines(chomp: true).first, err, status]
  end

  # Two ranges of the copy, merged, are the file of one scan of it: the
  # library's shapes are each one row, which no part bands.
  def test_merge_adds_up_the_files_of_parts_of_a_copy
    rowshape("scan", "Member", "Loan", "--to", "4", "--out", path("prod-1.json"))
    rowshape("scan", "Member", "Loan", "--from", "4", "--out", path("prod-2.json"))
    rowshape("scan", "Member", "Loan", "--out", path("prod.json"))
    out, err, status = rowshape("merge", path("prod-1.json"), path("prod-2.json"), "--out", path("merged.json"))
    assert_equal ["wrote #{path("merged.json")}\nloans rows=7 shapes=7\nmembers rows=6 shapes=6\n", "", 0], [out, err, status]
    assert_equal File.read(path("prod.json")), File.read(path("merged.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("merge", "--out", path("x.json"))
    assert_equal ["", "no file #{path("none.json")}\n", 1], rowshape("merge", path("prod.json"), path("none.json"), "--out", path("x.json"))
    assert_equal ["", "no file #{path("none.json")}\n", 1], rowshape("gaps", path("none.json"), path("prod.json"))
  end

  # --all reads every model of the app and --table a table with no model.
  # A table that cannot be read is said on stderr at once, named in the
  # file and the summary, and the others are written; the command exits 1.
  def test_every_table_is_read_and_one_that_cannot_be_is_named
    out, err, status = rowshape("scan", "--all", "--table", "legacy_fines", "--out", path("all.json"))
    assert_equal [<<~TEXT, 1], [out, status]
      wrote #{path("all.json")}
      cards rows=6 shapes=5
      holds rows=7 shapes=7
      items rows=5 shapes=5
      legacy_fines rows=2 shapes=2
      loans rows=7 shapes=7
      members rows=6 shapes=6
      reviews error ActiveRecord::StatementInvalid
      visits error Rowshape::Error
    TEXT
    reviews, visits = err.lines(chomp: true)
    assert_match(/\Areviews: ActiveRecord::StatementInvalid: ./, reviews)
    assert_equal "visits: Rowshape::Error: visits has no primary key, and a scan pages by it", visits
    assert_equal({"reviews" => "ActiveRecord::StatementInvalid", "visits" => "Rowshape::Error"}, Rowshape.load(path("all.json")).unread)
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "--out", path("x.json"))
  end

  # gaps names a table either file could not read before anything else,
  # and exits 1, since its gaps are not known. rows refuses it.
  def test_a_table_that_was_not_read_is_named_before_the_gaps
    rowshape("scan", "Member", "Visit", "--out", path("prod.json"))
    rowshape("scan", "Member", "--sample", "2", "--out", path("test.json"))
    out, err, status = rowshape("gaps", path("prod.json"), path("test.json"))
    assert_equal [<<~TEXT, "", 1], [out.lines.first(2).join, err, status]
      visits error Rowshape::Error in #{path("prod.json")}: its rows were not read
      members sample 1/2 in #{path("test.json")}: a shape few rows hold can be missing
    TEXT
    # A decided gap of a table not read is neither decided nor stale: no
    # one can say yet whether it is still a gap.
    File.write(path("decided.txt"), "visits feature visited_at nil # chance\nvisits.visited_at kind time in PROD, string in TEST # chance\n")
    out, = rowshape("gaps", path("prod.json"), path("test.json"), "--decided", path("decided.txt"))
    assert_equal ["0 decided\n"], out.lines.grep(/\A(stale|\d+ decided)/)
    assert_equal ["", "visits was not read: Rowshape::Error\n", 1], rowshape("rows", path("prod.json"), "visits")
    assert_equal ["wrote #{path("merged.json")}\nmembers rows=6 shapes=6\nvisits error Rowshape::Error\n", "", 1], rowshape("merge", path("prod.json"), "--out", path("merged.json"))
  end

  # A scan stopped midway goes on with --resume from the place it kept
  # beside the file, writes the file of one scan, and deletes the place. A
  # scan without --resume refuses to start where a place is kept.
  def test_a_scan_stopped_midway_goes_on_with_resume
    rowshape("scan", "Member", "Loan", "--out", path("whole.json"))
    # The copy as it is: Library.connect would make its tables again.
    ActiveRecord::Base.establish_connection(Library.config(@prod))
    stop = ->(table, read) { raise Interrupt if table == "loans" && read > 2 }
    assert_raises(Interrupt) { Rowshape.scan([Member, Loan], batch: 2, progress: stop, checkpoint: Rowshape::Checkpoint.new(path("prod.json.checkpoint"))) }
    ActiveRecord::Base.remove_connection
    assert_equal %w[loans.json members.json], Dir.children(path("prod.json.checkpoint")).sort
    refusal = "#{path("prod.json.checkpoint")} holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again\n"
    assert_equal ["", refusal, 1], rowshape("scan", "Member", "Loan", "--out", path("prod.json"))
    assert_equal ["wrote #{path("prod.json")}\nloans rows=7 shapes=7\nmembers rows=6 shapes=6\n", "", 0], rowshape("scan", "Member", "Loan", "--resume", "--pause", "1", "--out", path("prod.json"))
    assert_equal File.read(path("whole.json")), File.read(path("prod.json"))
    refute File.exist?(path("prod.json.checkpoint"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--pause", "0", "--out", path("x.json"))
  end

  # A place is kept while a table was not read, so a second run reads that
  # table alone.
  def test_a_resumed_scan_reads_again_only_the_table_it_could_not_read
    out, _, status = rowshape("scan", "Member", "Visit", "--resume", "--out", path("prod.json"))
    assert_equal ["wrote #{path("prod.json")}\nmembers rows=6 shapes=6\nvisits error Rowshape::Error\n", 1], [out, status]
    assert_equal %w[members.json], Dir.children(path("prod.json.checkpoint"))
    assert_equal ["wrote #{path("prod.json")}\nmembers rows=6 shapes=6\n", "", 0], rowshape("scan", "Member", "--resume", "--progress", "--out", path("prod.json"))
    refute File.exist?(path("prod.json.checkpoint"))
  end

  # Ctrl-C stops a scan with 130 and says how to go on, and the same
  # command goes on from the place the stopped one kept.
  def test_an_interrupted_scan_says_how_to_go_on
    rowshape("scan", "Member", "Loan", "--out", path("whole.json"))
    command = [RbConfig.ruby, EXE, "scan", "Member", "Loan", "--resume", "--batch", "1", "--pause", "200", "--out", path("prod.json")]
    Open3.popen3({"LIBRARY_DATABASE" => @prod}, *command, chdir: APP) do |stdin, stdout, stderr, thread|
      stdin.close
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
      sleep 0.05 until File.exist?(path("prod.json.checkpoint/members.json")) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      Process.kill("INT", thread.pid)
      assert_equal ["", "stopped: run the same command to go on from #{path("prod.json.checkpoint")}\n", 130], [stdout.read, stderr.read, thread.value.exitstatus]
    end
    assert_equal ["wrote #{path("prod.json")}\nloans rows=7 shapes=7\nmembers rows=6 shapes=6\n", "", 0], rowshape("scan", "Member", "Loan", "--resume", "--out", path("prod.json"))
    assert_equal File.read(path("whole.json")), File.read(path("prod.json"))
  end
end
