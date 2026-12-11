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
    assert_equal ["wrote #{path("high.json")}\nloans rows=3 shapes=3\nmembers rows=4 shapes=4\n", "", 0], rowshape("scan", "Member", "Loan", "--from", "3", "--out", path("high.json"))
    assert_equal ["wrote #{path("low.json")}\nloans rows=2 shapes=2\nmembers rows=2 shapes=2\n", "", 0], rowshape("scan", "Member", "Loan", "--to", "3", "--batch", "1", "--out", path("low.json"))
    assert_equal ["", "members.id is an integer, and x is none\n", 1], rowshape("scan", "Member", "--from", "x", "--out", path("x.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--batch", "0", "--out", path("x.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--from", "--out", path("x.json"))
  end

  # The app's environment holds no encryption key, as a copy read on a
  # machine without the app's credentials has none. The holder's class
  # needs none, and the rule, which reads the holder, gives the error.
  def test_an_encrypted_column_needs_no_key_and_the_rule_says_what_a_missing_key_raises
    assert_equal ["wrote #{path("cards.json")}\ncards rows=6 shapes=2\n", "", 0], rowshape("scan", "Card", "--out", path("cards.json"))
    assert_equal [%w[nil holder:blank], ["set", "raised ActiveRecord::Encryption::Errors::Configuration"]],
      Rowshape.load(path("cards.json")).table("cards").counts.keys.map { _1.to_h.values_at("holder", "rule") }.sort
  end

  # A sample is named on its tables when it is written, and gaps names it
  # before anything else.
  def test_a_sample_is_named_before_the_gaps
    out, err, status = rowshape("scan", "Member", "Loan", "--sample", "2", "--out", path("sample.json"))
    assert_equal ["wrote #{path("sample.json")}\nloans rows=2 shapes=2 sample=1/2\nmembers rows=2 shapes=2 sample=1/2\n", "", 0], [out, err, status]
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
    assert_equal ["wrote #{path("merged.json")}\nloans rows=5 shapes=5\nmembers rows=6 shapes=6\n", "", 0], [out, err, status]
    assert_equal File.read(path("prod.json")), File.read(path("merged.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("merge", "--out", path("x.json"))
    assert_equal ["", "no file #{path("none.json")}\n", 1], rowshape("merge", path("prod.json"), path("none.json"), "--out", path("x.json"))
    assert_equal ["", "no file #{path("none.json")}\n", 1], rowshape("gaps", path("none.json"), path("prod.json"))
  end
end
