# frozen_string_literal: true

require "test_helper"
require "active_record"
require "open3"
require "stringio"
require "tmpdir"
require "rowshape/cli"
require_relative "fixtures/library/library"

# Runs the real executable on real files: the library app's databases, and
# the shape files the command writes from them.
class CLITest < Minitest::Test
  EXE = File.expand_path("../exe/rowshape", __dir__)
  APP = File.expand_path("fixtures/library", __dir__)

  def setup
    @dir = Dir.mktmpdir("rowshape")
    @now = seed("now") { Library.today! }
    @prod = seed("prod") do
      Library.today!
      Library.legacy!
    end
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def seed(role)
    database = Library.database(role, dir: @dir)
    Library.connect(database)
    yield
    ActiveRecord::Base.remove_connection
    database
  end

  def rowshape(*args, database: @now, chdir: APP)
    out, err, status = Open3.capture3({"LIBRARY_DATABASE" => database}, RbConfig.ruby, EXE, *args, chdir:)
    [out.force_encoding(Encoding::UTF_8), err.force_encoding(Encoding::UTF_8), status.exitstatus]
  end

  def scan(name, database)
    path = File.join(@dir, name)
    out, err, status = rowshape("scan", "Member", "Loan", "--out", path, database:)
    assert_equal [0, ""], [status, err]
    [path, out]
  end

  def test_scan_writes_a_file_and_gaps_lists_what_only_production_has
    now, out = scan("now.json", @now)
    assert_equal "wrote #{now}\nloans rows=5 shapes=5\nmembers rows=6 shapes=6\n", out
    prod, = scan("prod.json", @prod)
    assert_equal ["", "", 0], rowshape("gaps", now, now)

    out, err, status = rowshape("gaps", prod, now)
    assert_equal [1, ""], [status, err]
    assert_equal <<~'TEXT', out
      loans feature borrowed_at <=> returned_at after rows=1 echoes=2
      loans feature member parent missing rows=1 echoes=2
      loans feature renewals <min rows=1 echoes=1
      loans candidate pair lost true + returned_at set rows=1 echoes=3
      loans candidate pair member.status =closed + returned_at nil rows=1 echoes=10
      loans row rule=ok {"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"basic","status":"closed"}}
      loans row rule=ok {"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"} parents={"member":{"plan":"basic","status":"closed"}}
      loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"} parents={"member":{"plan":"basic","status":"active"}}
      loans row rule=renewals:greater_than_or_equal_to {"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"basic","status":"active"}}
      loans row rule=ok {"member_id":1,"title":"ああ","renewals":3,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":"missing"}
      members feature fines_cents >max rows=1 echoes=1
      members feature name empty rows=1 echoes=1
      members feature name len 2+ [ascii] pad rows=1
      members feature name len >20 [ascii] rows=1 echoes=1
      members feature plan not listed rows=1 echoes=1
      members feature preferences string rows=1
      members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
      members row rule=name:blank {"name":"","plan":"plus","status":"active","fines_cents":1,"preferences":{"a":null,"b":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
      members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","status":"closed","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"} children={"loans":"2+"}
      members row rule=plan:inclusion {"name":"aa","plan":"a","status":"active","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
      members row rule=ok {"name":"a ","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"2+"}
      members row rule=ok {"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
      members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
    TEXT

    out, err, status = rowshape("gaps", prod, now, "--all")
    assert_equal [1, ""], [status, err]
    # --all prints each feature an echo stood for, and each pair.
    assert_equal <<~TEXT, out.lines.grep(/\Aloans feature /).join
      loans feature borrowed_at <=> returned_at after rows=1
      loans feature member parent missing rows=1
      loans feature member.plan n/a rows=1
      loans feature member.status n/a rows=1
      loans feature renewals <min rows=1
      loans feature returned_at <=> created_at before rows=1
      loans feature returned_at <=> updated_at before rows=1
      loans feature rule renewals:greater_than_or_equal_to rows=1
    TEXT
    assert_equal <<~TEXT, out.lines.grep(/ candidate /).join
      loans candidate pair borrowed_at <=> returned_at before + lost true rows=1
      loans candidate pair borrowed_at <=> returned_at n/a + member.status =closed rows=1
      loans candidate pair borrowed_at <=> returned_at n/a + title len 2+ [ascii space] rows=1
      loans candidate pair borrowed_at <=> updated_at same + member.status =closed rows=1
      loans candidate pair borrowed_at <=> updated_at same + renewals in rows=1
      loans candidate pair borrowed_at <=> updated_at same + title len 2+ [ascii space] rows=1
      loans candidate pair lost true + returned_at set rows=1
      loans candidate pair lost true + returned_at <=> created_at after rows=1
      loans candidate pair lost true + returned_at <=> updated_at same rows=1
      loans candidate pair member.status =closed + returned_at nil rows=1
      loans candidate pair member.status =closed + returned_at <=> created_at n/a rows=1
      loans candidate pair member.status =closed + returned_at <=> updated_at n/a rows=1
      loans candidate pair returned_at nil + title len 2+ [ascii space] rows=1
      loans candidate pair returned_at <=> created_at n/a + title len 2+ [ascii space] rows=1
      loans candidate pair returned_at <=> updated_at n/a + title len 2+ [ascii space] rows=1
      members candidate pair created_at <=> deleted_at before + loans count 2+ rows=1
      members candidate pair deleted_at set + loans count 2+ rows=1
      members candidate pair loans count 2+ + name len 2+ [ascii digit space] rows=1
      members candidate pair loans count 2+ + preferences nil rows=1
      members candidate pair loans count 2+ + status =closed rows=1
      members candidate pair loans count 2+ + updated_at <=> deleted_at same rows=1
    TEXT
  end

  def test_rows_prints_the_smallest_row_of_each_shape_of_the_cover
    now, = scan("now.json", @now)
    assert_equal [<<~'JSONL', "", 0], rowshape("rows", now, "members")
      {"count":1,"shape":{"name":"len 1 [ascii]","plan":"=basic","status":"=active","fines_cents":"in","preferences":"object 1","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"1","rule":"ok"},"row":{"name":"a","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"1"}}
      {"count":1,"shape":{"name":"len 2+ [ascii]","plan":"=basic","status":"=active","fines_cents":"in","preferences":"nil","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"0","rule":"ok"},"row":{"name":"aa","plan":"basic","status":"active","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"0"}}
      {"count":1,"shape":{"name":"len 2+ [ja]","plan":"=plus","status":"=active","fines_cents":"min","preferences":"nil","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"0","rule":"ok"},"row":{"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"0"}}
      {"count":1,"shape":{"name":"len 2+ [ascii digit space]","plan":"=basic","status":"=closed","fines_cents":"max","preferences":"nil","created_at":"set","updated_at":"set","deleted_at":"set","created_at <=> deleted_at":"before","updated_at <=> deleted_at":"same","loans count":"1","rule":"ok"},"row":{"name":"a 0","plan":"basic","status":"closed","fines_cents":5000,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"},"children":{"loans":"1"}}
      {"count":1,"shape":{"name":"len 2+ [ascii]","plan":"=basic","status":"=active","fines_cents":"min","preferences":"object 1","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"2+","rule":"ok"},"row":{"name":"aa","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"2+"}}
      {"count":1,"shape":{"name":"len 2+ [ja]","plan":"=plus","status":"=active","fines_cents":"in","preferences":"object 2+","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"1","rule":"ok"},"row":{"name":"ああ","plan":"plus","status":"active","fines_cents":1,"preferences":{"a":null,"b":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"1"}}
    JSONL
  end

  def test_rows_omits_every_optional_field_when_the_scan_read_none
    path = File.join(@dir, "minimal.json")
    _, err, status = rowshape("scan", "Loan", "--counts", "hidden", "--no-rule", "--no-children", "--no-parents", "--out", path)
    assert_equal [0, ""], [status, err]
    out, err, status = rowshape("rows", path, "loans")
    assert_equal [0, ""], [status, err]
    refute_empty out
    out.each_line { assert_equal %w[shape row], JSON.parse(_1).keys }
  end

  def test_absent_prints_pairs_no_row_holds
    now, = scan("now.json", @now)
    assert_equal [<<~TEXT, "", 0], rowshape("absent", now, "loans", "--min-expected", "0.7")
      loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
      loans never lost true + returned_at set expected=0.8 echoes=3
      loans never member.plan =basic + title len 2+ [digit] expected=0.8
      loans never member.status =active + title len 2+ [ascii space] expected=0.8
      loans never renewals in + title len 2+ [ascii] expected=0.8
    TEXT
    assert_equal [<<~TEXT, "", 0], rowshape("absent", now, "loans", "--min-expected", "0.7", "--all")
      loans never borrowed_at <=> returned_at before + lost true expected=0.8
      loans never borrowed_at <=> updated_at before + renewals max expected=0.8
      loans never borrowed_at <=> updated_at before + title len 2+ [ja] expected=0.8
      loans never lost true + returned_at set expected=0.8
      loans never lost true + returned_at <=> created_at after expected=0.8
      loans never lost true + returned_at <=> updated_at same expected=0.8
      loans never member.plan =basic + title len 2+ [digit] expected=0.8
      loans never member.status =active + title len 2+ [ascii space] expected=0.8
      loans never renewals in + title len 2+ [ascii] expected=0.8
    TEXT
  end

  def test_results_prints_each_row_with_its_id
    out, err, status = rowshape("results", "Loan")
    assert_equal [0, ""], [status, err]
    assert_equal 5, out.lines.size
    assert_equal %({"table":"loans","id":1,"key":[["member_id","set"],["title","len 2+ [ascii]"],["renewals","min"],["lost","false"],["borrowed_at","set"],["returned_at","set"],["created_at","set"],["updated_at","set"],["borrowed_at <=> returned_at","before"],["borrowed_at <=> created_at","same"],["borrowed_at <=> updated_at","before"],["returned_at <=> created_at","after"],["returned_at <=> updated_at","same"],["member parent","present"],["member.plan","=basic"],["member.status","=active"],["rule","ok"]]}\n), out.lines.first
  end

  def test_scan_keeps_the_keys_of_each_column_keys_names
    path = File.join(@dir, "keys.json")
    out, err, status = rowshape("scan", "Member", "--keys", "members.preferences", "--out", path)
    assert_equal [0, ""], [status, err]
    assert_equal "wrote #{path}\nmembers rows=6 shapes=6\n", out
    assert_includes File.read(path), %({"name":"preferences","kind":"json","min":null,"max":null,"max_length":null,"listed":null,"keys":true})
    assert_includes File.read(path), %(["preferences","object {language:string, newsletter:bool}"])
  end

  def test_scan_reads_the_parent_columns_parents_names_and_no_parent_with_no_parents
    path = File.join(@dir, "parents.json")
    out, err, status = rowshape("scan", "Loan", "--parents", "loans.member.deleted_at", "--out", path)
    assert_equal [0, "", "wrote #{path}\nloans rows=5 shapes=5\n"], [status, err, out]
    assert_includes File.read(path), %({"name":"deleted_at","kind":"time","min":null,"max":null,"max_length":null,"listed":null,"keys":false}]})
    assert_includes File.read(path), %(["member parent","present"],["member.plan","=basic"],["member.status","=closed"],["member.deleted_at","set"],["rule","ok"])

    out, err, status = rowshape("scan", "Loan", "--no-parents", "--out", path)
    assert_equal [0, "", "wrote #{path}\nloans rows=5 shapes=5\n"], [status, err, out]
    assert_includes File.read(path), %("parents": [],)
    refute_includes File.read(path), "member parent"

    assert_equal ["", "no parent column loans.member.deleted in the parents of loans\n", 1], rowshape("scan", "Loan", "--parents", "loans.member.deleted", "--out", path)
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Loan", "--out", path, "--parents")
  end

  # A file that hides its counts holds 1 for every shape, and no command
  # says how many rows hold one: the summary, gaps, and rows print no
  # count, and absent, which weighs pairs by them, refuses the file.
  # Hidden files merge with each other, as hidden.
  def test_a_file_that_hides_its_counts_names_which_shapes_exist_and_no_rows
    path = File.join(@dir, "hidden.json")
    out, err, status = rowshape("scan", "Member", "Loan", "--counts", "hidden", "--out", path, database: @prod)
    assert_equal [0, "", "wrote #{path}\nloans shapes=7\nmembers shapes=6\n"], [status, err, out]
    assert_equal [1], Rowshape.load(path).tables.values.flat_map { _1.counts.values }.uniq
    assert_includes File.read(path), %("scan": {"columns":true,"rule":true,"children":true,"parents":true,"counts":"hidden"},)
    now, = scan("now.json", @now)
    out, err, status = rowshape("gaps", path, now)
    assert_equal [1, ""], [status, err]
    assert_equal ["loans feature borrowed_at <=> returned_at after echoes=2", "members candidate pair deleted_at set + loans count 2+ echoes=5"], out.lines(chomp: true).grep_v(/ row /).values_at(0, -1)
    refute_includes out, "rows="
    # With no counts, the tables with the most lines come first.
    assert_equal ["members features=6 pairs=1\nloans features=3 pairs=2\n", "", 1], rowshape("gaps", path, now, "--summary")
    # The counts of the tests' side are never printed, so it may hide them.
    prod, = scan("prod.json", @prod)
    assert_equal [0, ""], rowshape("gaps", prod, path).values_at(2, 1)
    out, = rowshape("rows", path, "members")
    assert out.lines.all? { _1.start_with?(%({"shape":)) }
    assert_equal ["", "#{path} hides its counts, and absent weighs each pair by them\n", 1], rowshape("absent", path, "loans")
    out, err, status = rowshape("merge", path, path, "--out", File.join(@dir, "twice.json"))
    assert_equal [0, "", "wrote #{File.join(@dir, "twice.json")}\nloans shapes=7\nmembers shapes=6\n"], [status, err, out]
    assert_equal File.read(path), File.read(File.join(@dir, "twice.json"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--counts", "none", "--out", path)
  end

  # gaps refuses two files whose scans read other features: a feature one
  # side never read would be a gap by the switch alone.
  def test_gaps_refuses_files_of_other_switches
    prod, = scan("prod.json", @prod)
    bare = File.join(@dir, "bare.json")
    rowshape("scan", "Member", "Loan", "--no-children", "--out", bare)
    assert_equal ["", "scan differs: children true in #{prod}, false in #{bare}\n", 1], rowshape("gaps", prod, bare)
  end

  DECIDED = <<~TEXT
    # Gaps of the library app that the team decided.

    loans feature borrowed_at <=> returned_at after # should not exist: reported as a data fix
    loans feature returned_at <=> created_at before # should not exist: the same loan
    loans feature returned_at <=> updated_at before # should not exist: the same loan
    loans feature member parent missing # should not exist: reported, with the foreign key loans lack
    loans feature member.plan n/a # should not exist: the loan whose member is missing
    loans feature member.status n/a # should not exist: the loan whose member is missing
    loans candidate pair member.status =closed + returned_at nil # should not exist: reported as a data fix
    members feature name empty # today's code must handle it: a test plants it
    members feature rule name:blank # today's code must handle it: the member with an empty name
  TEXT

  # The decided lines are left out, with the row lines that only they
  # needed; a decided gap the tests now make is stale, and exits 1.
  def test_gaps_leaves_out_what_a_file_decides_and_names_each_line_no_longer_a_gap
    prod, = scan("prod.json", @prod)
    now, = scan("now.json", @now)
    decided = File.join(@dir, "decided.txt")
    File.write(decided, DECIDED)
    out, err, status = rowshape("gaps", prod, now, "--decided", decided)
    assert_equal [1, ""], [status, err]
    assert_equal <<~TEXT, out.lines.grep_v(/ row /).join
      loans feature renewals <min rows=1 echoes=1
      loans candidate pair lost true + returned_at set rows=1 echoes=3
      members feature fines_cents >max rows=1 echoes=1
      members feature name len 2+ [ascii] pad rows=1
      members feature name len >20 [ascii] rows=1 echoes=1
      members feature plan not listed rows=1 echoes=1
      members feature preferences string rows=1
      members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
      4 decided
    TEXT
    assert_equal [2, 5], %w[loans members].map { |table| out.lines.grep(/\A#{table} row /).size }

    caught = scan("caught.json", seed("caught") do
      Library.today!
      Rowshape.plant(Member, {"name" => "", "plan" => "plus", "status" => "active", "fines_cents" => 1, "preferences" => {"a" => nil, "b" => nil}, "created_at" => "2000-01-01T00:00:00Z", "updated_at" => "2000-01-01T00:00:00Z"})
    end).first
    out, err, status = rowshape("gaps", prod, caught, "--decided", decided)
    assert_equal [1, ""], [status, err]
    assert_equal <<~TEXT, out.lines.grep(/\A(stale|\d+ decided)/).join
      stale members feature name empty # today's code must handle it: a test plants it
      stale members feature rule name:blank # today's code must handle it: the member with an empty name
      3 decided
    TEXT

    every = File.join(@dir, "every.txt")
    File.write(every, rowshape("gaps", prod, now).first.lines.grep_v(/ row /).map { "#{_1.chomp.sub(/ rows=\d+( echoes=\d+)?\z/, "")} # chance\n" }.join)
    assert_equal ["12 decided\n", "", 0], rowshape("gaps", prod, now, "--decided", every)
    File.write(every, "members feature name empty rows=1 # chance\n")
    assert_equal ["", "#{every}:1: leave out rows= and echoes=, which move with every scan: members feature name empty rows=1 # chance\n", 1], rowshape("gaps", prod, now, "--decided", every)
    File.write(every, "members feature name empty\n")
    assert_equal ["", "#{every}:1: no reason: write the gap, then \" # \" and why it is decided\n", 1], rowshape("gaps", prod, now, "--decided", every)
    assert_equal ["", "no file #{File.join(@dir, "none.txt")}\n", 1], rowshape("gaps", prod, now, "--decided", File.join(@dir, "none.txt"))
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("gaps", prod, now, "--decided")
  end

  # The first reading of a large app: one line per table, the most rows
  # first, then the lines of one table at a time. A wildcard decides a
  # table, or each line whose own features read a column, and is stale
  # where it reaches no line. The pair of the discarded member stays: one
  # of its echoes reads the name, and it reads none.
  def test_gaps_summary_names_each_table_and_gaps_of_tables_prints_theirs_alone
    prod, = scan("prod.json", @prod)
    now, = scan("now.json", @now)
    assert_equal [<<~TEXT, "", 1], rowshape("gaps", prod, now, "--summary")
      members rows=6 features=6 pairs=1
      loans rows=5 features=3 pairs=2
    TEXT
    assert_equal ["members rows=6 features=10 pairs=6\nloans rows=5 features=8 pairs=15\n", "", 1], rowshape("gaps", prod, now, "--summary", "--all")
    # A table with no line is no line of the summary either.
    assert_equal ["", "", 0], rowshape("gaps", prod, prod, "--summary")
    out, err, status = rowshape("gaps", prod, now, "members")
    assert_equal [1, ""], [status, err]
    assert_equal rowshape("gaps", prod, now).first.lines.grep(/\Amembers /).join, out
    assert_equal ["", "no table visits in #{prod}\n", 1], rowshape("gaps", prod, now, "visits")

    decided = File.join(@dir, "decided.txt")
    File.write(decided, <<~TEXT)
      loans * # not tested now: the loans screen is being rewritten
      members.name * # not tested now: names come from the sign-up form
      members.nickname * # not tested now
    TEXT
    out, err, status = rowshape("gaps", prod, now, "--decided", decided)
    assert_equal [1, ""], [status, err]
    assert_equal <<~TEXT, out.lines.grep_v(/ row /).join
      members feature fines_cents >max rows=1 echoes=1
      members feature plan not listed rows=1 echoes=1
      members feature preferences string rows=1
      members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
      stale members.nickname * # not tested now
      8 decided
    TEXT
    assert_equal [<<~TEXT, "", 1], rowshape("gaps", prod, now, "--decided", decided, "--summary")
      members rows=3 features=3 pairs=1 decided=3 stale=1
      loans rows=0 features=0 pairs=0 decided=5
      8 decided
    TEXT
    # A line of a table not named is neither decided nor stale.
    assert_equal ["5 decided\n", "", 0], rowshape("gaps", prod, now, "loans", "--decided", decided)
  end

  def test_scan_leaves_out_what_except_names
    path = File.join(@dir, "except.json")
    out, err, status = rowshape("scan", "Member", "Loan", "--except", "members.name", "--except", "loans.member.plan", "--out", path, database: @prod)
    assert_equal ["wrote #{path}\nloans rows=7 shapes=7\nmembers rows=6 shapes=6\n", "", 0], [out, err, status]
    file = Rowshape.load(path)
    assert_nil file.table("members").table.column("name")
    assert_equal ["status"], file.table("loans").table.parents.first.columns.map(&:name)
    missing = File.join(@dir, "missing.json")
    assert_equal ["", "no table, column, or association members.nmae to leave out of members, loans\n", 1],
      rowshape("scan", "Member", "Loan", "--except", "members.nmae", "--out", missing, database: @prod)
    refute_path_exists missing
  end

  def test_audit_lists_the_names_listed_values_and_keys_and_refuses_text_outside_the_grammar
    path = File.join(@dir, "prod.json")
    assert_equal 0, rowshape("scan", "Member", "Loan", "--keys", "members.preferences", "--out", path, database: @prod).last
    assert_equal [<<~TEXT, "", 0], rowshape("audit", path)
      tables 2: loans, members
      columns loans 8: borrowed_at, created_at, lost, member_id, renewals, returned_at, title, updated_at
      columns loans.member 2: plan, status
      columns members 8: created_at, deleted_at, fines_cents, name, plan, preferences, status, updated_at
      associations loans 1: member
      associations members 1: loans
      errors loans 1: greater_than_or_equal_to
      errors members 4: blank, inclusion, less_than_or_equal_to, too_long
      listed loans.member.plan 2: basic, plus
      listed loans.member.status 2: active, closed
      listed members.plan 2: basic, plus
      listed members.status 2: active, closed
      keys members.preferences 2: language, newsletter
    TEXT
    edited = File.join(@dir, "edited.json")
    File.write(edited, File.read(path).sub('["plan","=plus"]', '["plan","Mei Tanaka"]'))
    assert_equal ["", "#{edited}: members plan has no class \"Mei Tanaka\"\n", 1], rowshape("audit", edited)
    assert_equal ["", "#{edited}: members plan has no class \"Mei Tanaka\"\n", 1], rowshape("gaps", edited, path)
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("audit")
  end

  # The library app one month on lists gold, lets fines reach 9000, and
  # gives a member a nickname (fixtures/library/next.rb).
  NEXT = File.join(APP, "next")

  def next!(database)
    _, err, status = Open3.capture3({"LIBRARY_DATABASE" => database}, RbConfig.ruby, "-e", 'require "./config/environment"; Library.next!', chdir: NEXT)
    assert status.success?, err
    database
  end

  def scan_next(name, database)
    path = File.join(@dir, name)
    assert_equal ["", 0], rowshape("scan", "Member", "Loan", "--out", path, database:, chdir: NEXT).values_at(1, 2)
    path
  end

  # Last month's code read the copy and today's code the tests: gold is
  # not listed in one and =gold in the other, and 9000 is >max in one and
  # max in the other, so neither class is compared, and nor is a rule
  # that names an error on either column.
  def test_gaps_between_files_of_two_versions_of_the_code_names_each_difference_and_compares_the_rest
    prod, = scan("prod.json", @prod)
    tests = scan_next("today.json", next!(seed("today") { Library.today! }))
    out, err, status = rowshape("gaps", prod, tests)
    assert_equal [1, ""], [status, err]
    assert_equal <<~TEXT, out.lines.grep_v(/ row /).join
      loans.member.plan listed +gold only in TEST
      members.plan listed +gold only in TEST
      members.fines_cents max 5000 in PROD, 9000 in TEST
      members column nickname only in TEST
      loans feature borrowed_at <=> returned_at after rows=1 echoes=2
      loans feature member parent missing rows=1 echoes=2
      loans feature renewals <min rows=1 echoes=1
      loans candidate pair lost true + returned_at set rows=1 echoes=3
      loans candidate pair member.status =closed + returned_at nil rows=1 echoes=10
      members feature name empty rows=1 echoes=1
      members feature name len 2+ [ascii] pad rows=1
      members feature name len >20 [ascii] rows=1 echoes=1
      members feature preferences string rows=1
      members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
    TEXT

    # A difference is decided as a gap is, until production is scanned
    # with the code that made it.
    decided = File.join(@dir, "decided.txt")
    File.write(decided, DECIDED + "members column nickname only in TEST # production was scanned before the nickname\n")
    out, = rowshape("gaps", prod, tests, "--decided", decided)
    assert_equal <<~TEXT, out.lines.grep(/\A(members\.|members column|\d+ decided)/).join
      members.plan listed +gold only in TEST
      members.fines_cents max 5000 in PROD, 9000 in TEST
      5 decided
    TEXT
  end

  # Two scans of production a month apart, the newer as PROD: what the
  # code declares now, and the shapes the month brought.
  def test_gaps_between_two_scans_of_production_is_the_drift_of_its_rows
    prod, = scan("prod.json", @prod)
    newer = scan_next("newer.json", next!(seed("newer") { Library.today!; Library.legacy! }))
    out, err, status = rowshape("gaps", newer, prod)
    assert_equal [1, ""], [status, err]
    assert_equal <<~TEXT, out.lines.grep_v(/ row /).join
      loans.member.plan listed +gold only in PROD
      members.plan listed +gold only in PROD
      members.fines_cents max 9000 in PROD, 5000 in TEST
      members column nickname only in PROD
      loans candidate pair lost false + renewals min rows=1 echoes=3
      members candidate pair loans count 1 + name len 2+ [ascii] rows=1 echoes=1
    TEXT
  end

  # --progress takes the same scan and writes the same file. A line comes
  # only after a second, which a scan of the library app never reaches.
  def test_scan_with_progress_writes_the_same_file
    path = File.join(@dir, "progress.json")
    out, err, status = rowshape("scan", "Member", "Loan", "--progress", "--out", path)
    assert_equal [0, ""], [status, err]
    assert_equal "wrote #{path}\nloans rows=5 shapes=5\nmembers rows=6 shapes=6\n", out
    assert_equal File.read(scan("now.json", @now).first), File.read(path)
  end

  # One line at most each second, with the rows per second since the
  # table's scan began, read off a clock the test turns.
  def test_progress_is_a_line_at_most_once_a_second
    err = StringIO.new
    times = [0.0, 10.0, 10.5, 11.0, 11.5, 12.5, 20.0, 20.2, 21.2]
    progress = Rowshape::CLI.progress(err, -> { times.shift || raise("the clock ran out") })
    [["members", 0], ["members", 1000], ["members", 2000], ["members", 3000], ["members", 5000], ["loans", 0], ["loans", 1000], ["loans", 4000]].each { progress.call(*_1) }
    assert_equal "members rows=2000 rows/s=2000\nmembers rows=5000 rows/s=2000\nloans rows=4000 rows/s=3333\n", err.string
  end

  def test_an_error_loading_the_app_is_not_a_missing_model
    config = File.join(@dir, "config")
    Dir.mkdir(config)
    File.write(File.join(config, "environment.rb"), 'raise NameError, "internal detail"')
    path = File.join(@dir, "x.json")
    assert_equal ["", "NameError loading config/environment.rb\n", 1], rowshape("scan", "Member", "--out", path, chdir: @dir)
    refute File.exist?(path)
    assert_equal ["", "no model Catalog::Patron\n", 1], rowshape("scan", "Catalog::Patron", "--out", path)
  end

  def test_mistakes_are_named
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("gaps", "only-one.json")
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--out", "x.json", "--keys")
    assert_equal ["", Rowshape::CLI::USAGE, 2], rowshape("scan", "Member", "--out", "x.json", "--except")
    assert_equal ["", "no model Patron\n", 1], rowshape("scan", "Patron", "--out", File.join(@dir, "x.json"))
    assert_equal ["", "no config/environment.rb in #{File.realpath(@dir)}; run rowshape in the root of the app\n", 1], rowshape("scan", "Member", "--out", "x.json", chdir: @dir)
    now, = scan("now.json", @now)
    assert_equal ["", "no table patrons; the file has loans, members\n", 1], rowshape("rows", now, "patrons")
  end
end
