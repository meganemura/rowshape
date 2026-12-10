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
end
