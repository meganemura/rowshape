# frozen_string_literal: true

require "test_helper"
require "active_record"
require "open3"
require "tmpdir"
require "rowshape/cli"
require_relative "fixtures/library/catalog"

# rowshape verdicts on the library's copy, with the rules of today and
# with the stricter rules (fixtures/library/stricter.rb), each against its
# own test database's schema, and rowshape compare between them.
class VerdictsCLITest < Minitest::Test
  EXE = File.expand_path("../exe/rowshape", __dir__)
  APP = File.expand_path("fixtures/library", __dir__)
  STRICTER = File.join(APP, "stricter")

  def setup
    @dir = Dir.mktmpdir("rowshape")
    @copy = connect("prod") do
      Library.today!
      Catalog.today!
      Library.legacy!
      Catalog.legacy!
    end
    @base_schema = connect("base") {}
    @head_schema = Library.database("head", dir: @dir)
    script = 'require "active_record"; require "./catalog"; require "./stricter"; Library.stricter_schema!(ARGV.fetch(0))'
    _, err, status = Open3.capture3(RbConfig.ruby, "-e", script, @head_schema, chdir: APP)
    assert status.success?, err
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # A database of the library's tables, with what the block makes in it.
  def connect(role)
    database = Library.database(role, dir: @dir)
    Library.connect(database)
    Catalog.create_schema
    yield
    ActiveRecord::Base.remove_connection
    database
  end

  def rowshape(*args, chdir: @dir, schema: nil)
    env = {"LIBRARY_DATABASE" => @copy, "LIBRARY_SCHEMA" => schema}.compact
    out, err, status = Open3.capture3(env, RbConfig.ruby, EXE, *args, chdir:)
    [out.force_encoding(Encoding::UTF_8), err.force_encoding(Encoding::UTF_8), status.exitstatus]
  end

  def path(name) = File.join(@dir, name)

  def test_compare_names_the_table_error_and_file_on_each_unread_side
    %w[base head].each do |side|
      Rowshape::ShapeFile.new(tables: {}, unread: {"members" => "ActiveRecord::StatementInvalid"}, scan: Rowshape::Scan::VERDICTS).write(path("#{side}.json"))
    end
    assert_equal [<<~TEXT, "", 1], rowshape("compare", "base.json", "head.json")
      members error ActiveRecord::StatementInvalid in base.json: its rows were not read
      members error ActiveRecord::StatementInvalid in head.json: its rows were not read
    TEXT
  end

  # The verdicts of both sides, as base.json and head.json.
  def both
    out, err, status = rowshape("verdicts", "Member", "Loan", "Hold", "--out", path("base.json"), chdir: APP, schema: @base_schema)
    assert_equal ["", 0], [err, status]
    assert_equal <<~TEXT, out
      wrote #{path("base.json")}
      wrote #{path("base.json.rows")}
      holds rows=7 shapes=1
      loans rows=7 shapes=2
      members rows=6 shapes=5
    TEXT
    out, err, status = rowshape("verdicts", "Member", "Loan", "Hold", "--out", path("head.json"), chdir: STRICTER, schema: @head_schema)
    assert_equal ["", 0], [err, status]
    assert_equal <<~TEXT, out
      wrote #{path("head.json")}
      wrote #{path("head.json.rows")}
      holds rows=7 shapes=1
      loans rows=7 shapes=1
      members rows=6 shapes=5
    TEXT
  end

  def test_compare_prints_each_target_whose_count_the_stricter_rules_change
    both
    assert_equal [<<~TEXT, "", 1], rowshape("compare", "base.json", "head.json")
      holds unique member_id: 0 -> 1-4
      holds uniqueness member_id: 0 -> 1-4
      loans check renewals_in_range: 0 -> 1-4
      loans error renewals:greater_than_or_equal_to: 1-4 -> 0
      loans foreign key member_id: 0 -> 1-4
      members error preferences:blank: 0 -> 2-8
      members uniqueness name: 0 -> not counted (type)
      members.preferences not null: 0 -> 1-4
    TEXT
    # Each member over the new limit of fines, or with no preferences,
    # holds another error too, so the members move between combinations.
    # An error adds up the combinations that hold it: two of 1 to 4 rows
    # each are 2 to 8 rows, and fines of 1 to 4 rows before and 2 to 8
    # after can be the same count.
    assert_equal [<<~TEXT, "", 1], rowshape("compare", "base.json", "head.json", "--combinations")
      holds unique member_id: 0 -> 1-4
      holds uniqueness member_id: 0 -> 1-4
      loans check renewals_in_range: 0 -> 1-4
      loans error renewals:greater_than_or_equal_to: 1-4 -> 0
      loans foreign key member_id: 0 -> 1-4
      loans rule renewals:greater_than_or_equal_to: 1-4 -> 0
      members error preferences:blank: 0 -> 2-8
      members rule fines_cents:less_than_or_equal_to: 1-4 -> 0
      members rule fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank: 0 -> 1-4
      members rule fines_cents:less_than_or_equal_to,preferences:blank: 0 -> 1-4
      members rule plan:inclusion: 1-4 -> 0
      members uniqueness name: 0 -> not counted (type)
      members.preferences not null: 0 -> 1-4
    TEXT
    assert_equal ["", "", 0], rowshape("compare", "head.json", "head.json")
    out, err, status = rowshape("compare", "base.json", "head.json", "--json")
    assert_equal ["", 1, 8], [err, status, out.lines.size]
    assert_equal [
      %({"target":"holds unique member_id","observation":"x_constraint_broken","before":{"min":0,"max":0},"after":{"min":1,"max":4}}),
      %({"target":"members error preferences:blank","observation":"x_row_invalid","before":{"min":0,"max":0},"after":{"min":2,"max":8}}),
      %({"target":"members uniqueness name","observation":"x_constraint_broken","before":{"min":0,"max":0},"after":{"not_counted":"type"}})
    ], out.lines(chomp: true).values_at(0, 5, 6)
    # The keys of the rows whose verdict is not ok stay beside the file.
    assert_equal <<~TEXT, File.read(path("head.json.rows"))
      {"table":"members","id":2,"verdict":"name:blank"}
      {"table":"members","id":3,"verdict":"fines_cents:less_than_or_equal_to,preferences:blank"}
      {"table":"members","id":4,"verdict":"name:too_long"}
      {"table":"members","id":5,"verdict":"fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank"}
    TEXT
  end

  # The stricter Loan reads a loan of renewals below zero as renewed none
  # before it is checked: its verdict is of the row so rewritten, so it is
  # ok, and nothing is written, so the copy still holds it, and the check
  # the stricter schema adds counts it.
  def test_a_row_a_callback_rewrites_is_judged_as_rewritten_and_left_as_it_is
    both
    ActiveRecord::Base.establish_connection(Library.config(@copy))
    assert_equal [-1], Loan.where(title: "砂の女").pluck(:renewals)
    ActiveRecord::Base.remove_connection
    assert_equal({"loans" => [7]}, JSON.parse(File.read(path("head.json"))).fetch("tables").slice("loans").transform_values { |table| table.fetch("shapes").map { _1.fetch("count") } })
  end

  def test_compare_leaves_out_what_a_team_declared_and_names_each_declaration_the_files_do_not_meet
    both
    File.write(path("declared.md"), <<~MARKDOWN)
      # What the stricter rules do to production

      | Target | Observation | Before | After |
      | --- | --- | --- | --- |
      | `members.preferences not null` | x_constraint_broken | 0 | >0 |
      | members error preferences:blank | x_row_invalid | 0 | 2 |
      | members rule fines_cents:less_than_or_equal_to,preferences:blank | x_row_invalid | 0 | 1-4 |
      | loans error renewals:greater_than_or_equal_to | x_row_invalid | 1 | 0 |
      | loans check renewals_in_range | x_constraint_broken | 0 | 1 |
      | loans foreign key member_id | x_constraint_broken | 0 | 5 |
      | members unique name | x_constraint_broken | 0 | 0 |
      | members uniqueness name | x_constraint_broken | 0 | any |
      | page load | x_latency | 1 | 2 |
    MARKDOWN
    assert_equal [<<~TEXT, "", 1], rowshape("compare", "base.json", "head.json", "--declared", "declared.md")
      holds unique member_id: 0 -> 1-4
      holds uniqueness member_id: 0 -> 1-4
      mismatch loans foreign key member_id: 0 -> 1-4, declared 0 -> 5
      7 declared
    TEXT
    File.write(path("declared.md"), File.read(path("declared.md")).sub("| 0 | 5 |", "| 0 | >0 |") +
      "| holds unique member_id | x_constraint_broken | 0 | 2 |\n| holds uniqueness member_id | x_constraint_broken | 0 | 2 |\n")
    assert_equal ["10 declared\n", "", 0], rowshape("compare", "base.json", "head.json", "--declared", "declared.md")
  end

  def test_mistakes_are_named
    both
    usage = Rowshape::CLI::USAGE
    assert_equal ["", usage, 2], rowshape("verdicts", "Member", "--no-rule", "--out", path("x.json"), chdir: APP, schema: @base_schema)
    assert_equal ["", usage, 2], rowshape("verdicts", "Member", "--no-schema", "--schema-from", "test", "--out", path("x.json"), chdir: APP)
    assert_equal ["", usage, 2], rowshape("compare", "base.json", "head.json", "--json", "--declared", "declared.md")
    assert_equal ["", "no database primary in the test environment of the app's database configuration; name another environment or a URL\n", 1],
      rowshape("verdicts", "Member", "--out", path("x.json"), chdir: APP)
    _, err, status = rowshape("scan", "Member", "--out", path("scan.json"), chdir: APP)
    assert_equal ["", 0], [err, status]
    assert_equal ["", "scan.json is no file of rowshape verdicts: its scan read the columns\n", 1], rowshape("compare", "scan.json", "head.json")
    File.write(path("declared.md"), "| Target | Observation | Before | After |\n|---|---|---|---|\n| members unique name | x_row_invalid | 0 | 0 |\n")
    assert_equal ["", "declared.md:3: members unique name is observed as x_constraint_broken, not x_row_invalid\n", 1],
      rowshape("compare", "base.json", "head.json", "--declared", "declared.md")
    File.write(path("declared.md"), "| Target | Observation | Before | After |\n|---|---|---|---|\n| members unique name | x_constraint_broken | 0 | few |\n")
    assert_equal ["", %(declared.md:3: "few" is no count, range such as 1-4, >N, or any\n), 1], rowshape("compare", "base.json", "head.json", "--declared", "declared.md")
  end
end
