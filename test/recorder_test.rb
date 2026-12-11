# frozen_string_literal: true

require "test_helper"
require "active_record"
require "open3"
require "tmpdir"
require "rowshape/recorder"
require_relative "fixtures/library/library"

# A second model of members, as an app's admin pages have, whose name
# sorts before Member.
module Admin
  class Member < ActiveRecord::Base
    self.table_name = "members"
  end
end

# The recorder: the tables a statement writes, the shapes of a test's
# rows before they roll back, and the library app's own suite run with
# the README's lines, alone and in two workers.
class RecorderTest < Minitest::Test
  EXE = File.expand_path("../exe/rowshape", __dir__)
  APP = File.expand_path("fixtures/library", __dir__)
  SUITE = File.expand_path("fixtures/library/suite/library_test.rb", __dir__)
  LIB = File.expand_path("../lib", __dir__)

  def setup
    @dir = Dir.mktmpdir("rowshape")
  end

  def teardown
    ActiveRecord::Base.remove_connection
    FileUtils.remove_entry(@dir)
  end

  # Any way a statement names its table. A word after UPDATE that is no
  # table, as in an upsert, names no model, so nothing comes of it.
  def test_the_tables_a_statement_writes
    written = ->(sql) { Rowshape::Source::ActiveRecord.written(sql) }
    assert_equal ["members"], written.(%(INSERT INTO "members" ("name") VALUES (?)))
    assert_equal ["members"], written.("INSERT OR REPLACE INTO members (id) VALUES (1)")
    assert_equal ["members"], written.("REPLACE INTO `members` (`id`) VALUES (1)")
    assert_equal ["members"], written.("/* app:library */ INSERT INTO [members] (id) VALUES (1)")
    assert_equal ["members"], written.("UPDATE members SET status = 'closed' WHERE id = 1")
    assert_equal ["members"], written.(%(UPDATE "public"."members" SET "name" = $1))
    assert_equal ["members", "loans"], written.(%(DELETE FROM "members";\nINSERT INTO "members" ("id") VALUES (1);\nINSERT INTO "loans" ("id") VALUES (1)))
    assert_equal ["loans", "SET"], written.(%(INSERT INTO "loans" ("id") VALUES (1) ON CONFLICT ("id") DO UPDATE SET "title"=excluded."title"))
    assert_equal ["loans", "title"], written.("INSERT INTO `loans` (`title`) VALUES ('a') ON DUPLICATE KEY UPDATE `title` = VALUES(`title`)")
    assert_empty written.(%(SELECT "members".* FROM "members"))
  end

  def shapes(census) = census.counts.keys.map { _1.to_h.slice("name", "plan", "loans count") }

  # Each test's rows are read before its transaction rolls back: a scan
  # after it finds the seeds alone. A loan added reads its member again,
  # whose count of loans it changed, with no write to members.
  def test_a_test_s_rows_are_recorded_before_they_roll_back
    Library.connect(Library.database("test", dir: @dir))
    Library.today!
    out = File.join(@dir, "tmp/test.json")
    recorder = Rowshape::Recorder.new(models: [Member, Loan], out:).watch
    ActiveRecord::Base.transaction do
      Member.create!(name: "Kai", plan: "plus")
      recorder.record
      raise ActiveRecord::Rollback
    end
    alone = Member.find_by!(name: "Mei")
    ActiveRecord::Base.transaction do
      alone.loans.create!(title: "Momo")
      recorder.record
      raise ActiveRecord::Rollback
    end
    ActiveRecord::Base.transaction { recorder.record }
    assert_equal out, recorder.unwatch.write
    file = Rowshape.load(out)
    after = Rowshape.scan([Member, Loan])
    kai = {"name" => "len 2+ [ascii]", "plan" => "=plus", "loans count" => "0"}
    lent = {"name" => "len 2+ [ascii]", "plan" => "=basic", "loans count" => "1"}
    assert_equal [true, true], [kai, lent].map { shapes(file.table("members")).include?(_1) }
    assert_equal [false, false], [kai, lent].map { shapes(after.table("members")).include?(_1) }
    assert_empty after.table("members").counts.keys - file.table("members").counts.keys
    # The seeds were read by the first record, and again by the second,
    # whose loan reached members; the third test wrote nothing. So the
    # counts are not counts of rows.
    assert_equal [after.table("members").rows * 2 + 1, after.table("loans").rows * 2 + 1], %w[members loans].map { recorder.file.table(_1).rows }
  end

  # A recorder made like production's file takes its switches, keys, and
  # parent columns, and records a model of each of its tables: the one
  # named after the table, not Admin::Member, which reads members as no
  # scan of production did, with no listed plan.
  def test_like_takes_production_s_switches_keys_and_parent_columns
    Library.connect(Library.database("test", dir: @dir))
    Library.today!
    prod = File.join(@dir, "prod.json")
    Rowshape.scan([Member, Loan], keys: ["members.preferences"], parent_columns: ["loans.member.deleted_at"], children: false).write(prod)
    recorder = Rowshape::Recorder.new(like: prod, out: File.join(@dir, "test.json"))
    recorder.record
    file = recorder.file
    assert_equal Rowshape.load(prod).scan, file.scan
    assert_equal %w[loans members], file.tables.keys.sort
    assert_equal [true], file.table("members").table.columns.select(&:keys).map { _1.name == "preferences" }
    assert_equal %w[plan status deleted_at], file.table("loans").table.parents.first.columns.map(&:name)
    assert_empty file.table("members").table.children
    assert_equal Rowshape.load(prod).table("members").table, file.table("members").table
    assert_equal %w[Member Loan], Rowshape::Source::ActiveRecord.models_of(%w[members loans legacy_fines]).map(&:name)
  end

  def suite(workers)
    FileUtils.mkdir_p(File.join(@dir, "tmp"))
    env = {"LIBRARY_DIR" => @dir, "LIBRARY_WORKERS" => workers.to_s}
    out, err, status = Open3.capture3(env, RbConfig.ruby, "-I", LIB, SUITE, chdir: @dir)
    assert status.success?, "#{out}\n#{err}"
    assert_match(/5 runs, 7 assertions, 0 failures, 0 errors, 0 skips/, out)
    Rowshape.load(File.join(@dir, "tmp/test.json"))
  end

  # The README's lines in the library app's suite, which builds rows in
  # each test and rolls them back. gaps then finds no shape the suite
  # makes, among them the member with an empty name a test planted. Two
  # workers write two parts, which the suite's process joins into the
  # same shapes and deletes.
  def test_the_library_suite_records_the_shapes_its_tests_make
    prod = Library.database("prod", dir: @dir)
    Library.connect(prod)
    Library.today!
    Library.legacy!
    ActiveRecord::Base.remove_connection
    FileUtils.mkdir_p(File.join(@dir, "tmp"))
    _, err, status = Open3.capture3({"LIBRARY_DATABASE" => prod}, RbConfig.ruby, EXE, "scan", "Member", "Loan", "--keys", "members.preferences", "--out", File.join(@dir, "tmp/prod.json"), chdir: APP)
    assert_equal [true, ""], [status.success?, err]

    alone = suite(1)
    out, err, status = Open3.capture3(RbConfig.ruby, EXE, "gaps", File.join(@dir, "tmp/prod.json"), File.join(@dir, "tmp/test.json"))
    out = out.force_encoding(Encoding::UTF_8)
    assert_equal [1, ""], [status.exitstatus, err]
    assert_equal <<~TEXT, out.lines.grep_v(/ row /).join
      loans feature borrowed_at <=> returned_at after rows=1
      loans feature member parent missing rows=1
      loans feature member.plan n/a rows=1
      loans feature member.status n/a rows=1
      loans feature renewals <min rows=1
      loans feature returned_at <=> created_at before rows=1
      loans feature returned_at <=> updated_at before rows=1
      loans feature rule renewals:greater_than_or_equal_to rows=1
      loans candidate pair lost true + returned_at set rows=1 echoes=3
      loans candidate pair member.status =closed + returned_at nil rows=1 echoes=10
      members feature fines_cents >max rows=1
      members feature name len 2+ [ascii] pad rows=1
      members feature name len >20 [ascii] rows=1
      members feature plan not listed rows=1
      members feature preferences string rows=1
      members feature rule fines_cents:less_than_or_equal_to rows=1
      members feature rule name:too_long rows=1
      members feature rule plan:inclusion rows=1
      members candidate pair deleted_at set + loans count 2+ rows=1 echoes=4
      members candidate pair loans count 1 + name empty rows=1 echoes=3
    TEXT

    File.delete(File.join(@dir, "tmp/test.json"))
    parallel = suite(2)
    assert_equal alone.tables.transform_values { _1.counts.keys.to_set }, parallel.tables.transform_values { _1.counts.keys.to_set }
    assert_equal %w[prod.json test.json], Dir.children(File.join(@dir, "tmp")).sort
  end
end
