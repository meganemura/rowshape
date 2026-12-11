# frozen_string_literal: true

require "test_helper"
require "active_record"
require "rowshape/hegel"
require_relative "fixtures/library/library"

class LibraryTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    Library.today!
  end

  def gap_lines(prod, now) = prod.tables.keys.sort.flat_map { (prod.table(_1) - now.table(_1)).lines }

  # The shape file of the copy is the same, byte for byte, on SQLite,
  # Postgres, and MySQL: legacy! leaves only rows every database holds.
  # The JSON column keeps its keys, so a key or a type that a database
  # changed would show. The file was written on SQLite, and each
  # database's CI job compares its own scan with it.
  EXPECTED = File.expand_path("fixtures/library/expected.json", __dir__)

  def test_the_copy_gives_the_same_shape_file_on_every_database
    Library.legacy!
    assert_equal File.read(EXPECTED, encoding: "UTF-8"), Rowshape.scan([Member, Loan], keys: ["members.preferences"], parent_columns: ["loans.member.deleted_at"]).to_json
  end

  def test_the_gaps_of_a_copy_with_rows_older_code_left
    now = Rowshape.scan([Member, Loan])
    Library.legacy!
    prod = Rowshape.scan([Member, Loan])
    assert_equal [
      "loans feature borrowed_at <=> returned_at after rows=1",
      "loans feature member parent missing rows=1",
      "loans feature member.plan n/a rows=1",
      "loans feature member.status n/a rows=1",
      "loans feature renewals <min rows=1",
      "loans feature returned_at <=> created_at before rows=1",
      "loans feature returned_at <=> updated_at before rows=1",
      "loans feature rule renewals:greater_than_or_equal_to rows=1",
      "loans candidate pair lost true + returned_at set rows=1 echoes=3",
      "loans candidate pair member.status =closed + returned_at nil rows=1 echoes=10",
      "loans row rule=ok {\"member_id\":1,\"title\":\"a a\",\"renewals\":1,\"lost\":false,\"borrowed_at\":\"2000-01-01T00:00:00Z\",\"returned_at\":null,\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\"} parents={\"member\":{\"plan\":\"basic\",\"status\":\"closed\"}}",
      "loans row rule=ok {\"member_id\":1,\"title\":\"a a\",\"renewals\":1,\"lost\":false,\"borrowed_at\":\"2000-01-02T00:00:01Z\",\"returned_at\":\"2000-01-01T00:00:00Z\",\"created_at\":\"2000-01-02T00:00:01Z\",\"updated_at\":\"2000-01-03T00:00:02Z\"} parents={\"member\":{\"plan\":\"basic\",\"status\":\"closed\"}}",
      "loans row rule=ok {\"member_id\":1,\"title\":\"aa\",\"renewals\":0,\"lost\":true,\"borrowed_at\":\"2000-01-01T00:00:00Z\",\"returned_at\":\"2000-01-02T00:00:01Z\",\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-02T00:00:01Z\"} parents={\"member\":{\"plan\":\"basic\",\"status\":\"active\"}}",
      "loans row rule=renewals:greater_than_or_equal_to {\"member_id\":1,\"title\":\"ああ\",\"renewals\":-1,\"lost\":false,\"borrowed_at\":\"2000-01-01T00:00:00Z\",\"returned_at\":null,\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\"} parents={\"member\":{\"plan\":\"basic\",\"status\":\"active\"}}",
      "loans row rule=ok {\"member_id\":1,\"title\":\"ああ\",\"renewals\":3,\"lost\":false,\"borrowed_at\":\"2000-01-01T00:00:00Z\",\"returned_at\":null,\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\"} parents={\"member\":\"missing\"}",
      "members feature fines_cents >max rows=1",
      "members feature name empty rows=1",
      "members feature name len 2+ [ascii] pad rows=1",
      "members feature name len >20 [ascii] rows=1",
      "members feature plan not listed rows=1",
      "members feature preferences string rows=1",
      "members feature rule fines_cents:less_than_or_equal_to rows=1",
      "members feature rule name:blank rows=1",
      "members feature rule name:too_long rows=1",
      "members feature rule plan:inclusion rows=1",
      "members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5",
      "members row rule=name:blank {\"name\":\"\",\"plan\":\"plus\",\"status\":\"active\",\"fines_cents\":1,\"preferences\":{\"a\":null,\"b\":null},\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\",\"deleted_at\":null} children={\"loans\":\"1\"}",
      "members row rule=fines_cents:less_than_or_equal_to {\"name\":\"a 0\",\"plan\":\"basic\",\"status\":\"closed\",\"fines_cents\":5001,\"preferences\":null,\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-02T00:00:01Z\",\"deleted_at\":\"2000-01-02T00:00:01Z\"} children={\"loans\":\"2+\"}",
      "members row rule=plan:inclusion {\"name\":\"aa\",\"plan\":\"a\",\"status\":\"active\",\"fines_cents\":1,\"preferences\":null,\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\",\"deleted_at\":null} children={\"loans\":\"0\"}",
      "members row rule=ok {\"name\":\"a \",\"plan\":\"basic\",\"status\":\"active\",\"fines_cents\":0,\"preferences\":{\"a\":null},\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\",\"deleted_at\":null} children={\"loans\":\"2+\"}",
      "members row rule=ok {\"name\":\"ああ\",\"plan\":\"plus\",\"status\":\"active\",\"fines_cents\":0,\"preferences\":\"\\\"\\\"\",\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\",\"deleted_at\":null} children={\"loans\":\"0\"}",
      "members row rule=name:too_long {\"name\":\"aaaaaaaaaaaaaaaaaaaaa\",\"plan\":\"basic\",\"status\":\"active\",\"fines_cents\":1,\"preferences\":{\"a\":null},\"created_at\":\"2000-01-01T00:00:00Z\",\"updated_at\":\"2000-01-01T00:00:00Z\",\"deleted_at\":null} children={\"loans\":\"1\"}"
    ], gap_lines(prod, now)
    assert_empty gap_lines(now, now)
  end

  # A smallest row, loaded the way the database would hand it back, with
  # as many loans as its counts name, has the same shape as the rows it
  # stands for, the rule's verdict included. A row's parent is no value
  # of the row; test_a_row_planted_after_its_parent_reads_back_as_its_shape
  # plants it.
  def test_the_smallest_row_of_each_shape_keeps_its_shape_on_the_real_model
    Library.legacy!
    loan = Rowshape.scan([Loan], parents: false).table("loans").smallest_rows.values.first
    { Member => "members", Loan => "loans" }.each do |model, name|
      census = Rowshape.scan([model], parents: false).table(name)
      features = Rowshape.features(census.table, count: Rowshape::Source::ActiveRecord.counter(model, census.table.children))
      census.smallest_rows.each.with_index(1000) do |(shape, row), id|
        census.children(shape).each do |association, klass|
          Rowshape::Count.build(association, klass, Rowshape::Kinds::Least).times { Loan.insert!(loan.merge("member_id" => id)) }
        end
        record = model.instantiate(row.transform_values { _1.is_a?(Time) ? _1.iso8601 : _1 }.merge("id" => id))
        assert_equal shape, Rowshape::Shape.new(features: features.call([record]).first), row.inspect
      end
    end
  end

  # Associations of each kind, on the members table: a count reads the
  # ones one query per batch can count, and keeps an association's scope
  # but its order.
  class Patron < ActiveRecord::Base
    self.table_name = "members"
    has_many :loans, foreign_key: "member_id"
    has_many :lost_loans, -> { where(lost: true).order(:title) }, class_name: "Loan", foreign_key: "member_id"
    has_one :first_loan, class_name: "Loan", foreign_key: "member_id"
    has_many :titles, through: :loans
    has_many :notes, as: :subject
    has_many :loans_since_joining, ->(patron) { where(borrowed_at: patron.created_at..) }, class_name: "Loan", foreign_key: "member_id"
  end

  def test_a_row_counts_its_children_with_one_query_per_association_and_batch
    Library.legacy!
    assert_equal %w[loans lost_loans first_loan], Rowshape::Source::ActiveRecord.table(Patron).children
    queries = []
    counting = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| queries << payload[:sql] if payload[:sql].include?("COUNT") }
    counts = Rowshape.scan([Patron], rule: false).table("members").counts.keys.map { _1.to_h.values_at("loans count", "lost_loans count", "first_loan count") }
    assert_equal [%w[0 0 0], %w[0 0 0], %w[1 1 1], %w[1 1 1], %w[2+ 0 2+], %w[2+ 1 2+]], counts.sort
    assert_equal 3, queries.size
    assert queries.none? { _1.include?("ORDER BY") }, queries.join("\n")
  ensure
    ActiveSupport::Notifications.unsubscribe(counting) if counting
  end

# Members as an app that soft-deletes them reads them: a default scope
# hides the discarded ones.
class Account < ActiveRecord::Base
  self.table_name = "members"
  default_scope { where(deleted_at: nil) }
end

# Belongs_to of each kind, on the loans table: a parent is found with
# one query per association and batch, with no scope, and one that the
# parent's default scope or the association's own scope leaves out is
# hidden, which one more query per such association and batch asks,
# without the scope's order. A key that names no row is missing.
class Slip < ActiveRecord::Base
  self.table_name = "loans"
  belongs_to :account, foreign_key: "member_id"
  belongs_to :active_account, -> { where(status: "active").order(:name) }, class_name: "Account", foreign_key: "member_id"
  belongs_to :account_when_borrowed, ->(slip) { where(created_at: ..slip.borrowed_at) }, class_name: "Account", foreign_key: "member_id"
end

def test_a_row_finds_its_parents_with_one_query_per_association_and_batch
  Library.legacy!
  assert_equal %w[account active_account], Rowshape::Source::ActiveRecord.table(Slip).parents.map(&:name)
  queries = []
  finding = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| queries << [payload[:name], payload[:sql]] if payload[:name].to_s.start_with?("Rowshape parents") }
  census = Rowshape.scan([Slip], rule: false, parent_columns: ["loans.account.deleted_at"]).table("loans")
  parents = census.counts.each_with_object(Hash.new(0)) { |(shape, count), sums| sums[shape.to_h.values_at("account parent", "account.deleted_at", "active_account parent")] += count }
  assert_equal({%w[present nil present] => 4, %w[hidden set hidden] => 2, %w[missing n/a missing] => 1}, parents)
  assert_equal ["Rowshape parents", "Rowshape parents", "Rowshape parents seen", "Rowshape parents seen"], queries.map(&:first).sort
  assert queries.none? { _1.last.include?("ORDER BY") }, queries.map(&:last).join("\n")
  queries.clear
  Rowshape.scan([Loan], rule: false)
  assert_equal ["Rowshape parents"], queries.map(&:first), "a parent with no scope is asked for once"
ensure
  ActiveSupport::Notifications.unsubscribe(finding) if finding
end

# A polymorphic belongs_to, whose parents are rows of more than one
# table: one query per type a batch names, and none for a type that
# names no model, whose text stays out of the file. Its id column is
# text, as such a column often is, and "1" names the member of id 1.
class Note < ActiveRecord::Base
  belongs_to :subject, polymorphic: true
end

def test_a_polymorphic_parent_is_found_by_its_type
  ActiveRecord::Schema.define { create_table(:notes, force: true) { _1.references :subject, polymorphic: true, type: :string } }
  Note.reset_column_information
  [["Member", "1"], ["Loan", "2"], ["Member", "999"], ["Scroll", "1"], ["String", "1"], [nil, nil]].each { |type, id| Rowshape.plant(Note, {"subject_type" => type, "subject_id" => id}) }
  assert_equal [Rowshape::Parent.new(name: "subject", foreign_key: "subject_id", foreign_type: "subject_type", columns: [])], Rowshape::Source::ActiveRecord.table(Note).parents
  queries = []
  finding = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| queries << payload[:sql] if payload[:name] == "Rowshape parents" }
  results = []
  lookup = Rowshape::Source::ActiveRecord.lookup(Note, Rowshape::Source::ActiveRecord.table(Note).parents)
  Rowshape::Source::ActiveRecord.each_result(Note, Rowshape.features(Rowshape::Source::ActiveRecord.table(Note), lookup:)) { results << _1[:key].find { |feature| feature.column == "subject parent" }.klass }
  assert_equal ["present", "present", "missing", "unknown type", "unknown type", "n/a"], results
  assert_equal 2, queries.size
  refute_match(/Scroll|String/, Rowshape.scan([Note]).to_json)
ensure
  ActiveSupport::Notifications.unsubscribe(finding) if finding
end

def test_parents_false_finds_no_parent
  file = Rowshape.scan([Loan], parents: false)
  assert_empty file.table("loans").table.parents
  assert file.table("loans").counts.keys.none? { _1.to_h.key?("member parent") }
end

def test_parent_columns_that_name_no_column_of_a_parent_are_refused_before_any_row_is_read
  error = assert_raises(Rowshape::Error) { Rowshape.scan([Member, Loan], parent_columns: ["loans.member.deleted_at", "loans.member.nickname", "members.loans.title"]) }
  assert_equal "no parent column loans.member.nickname, members.loans.title in the parents of members, loans", error.message
end

# The skill's way with a row line whose parent production lacks or holds
# in a state the tests never make: plant the parent first, the smallest
# member with the line's parent columns put in, then the row with its
# key pointing at it; for a missing parent, the row last, with a key no
# member has. Each reads back as the shape of its line.
def test_the_rows_of_a_gap_plant_after_their_parents_and_read_back_as_their_shapes
  now = Rowshape.scan([Member, Loan])
  Library.legacy!
  prod = Rowshape.scan([Member, Loan])
  gap = prod.table("loans") - now.table("loans")
  member = now.table("members").smallest_rows.values.first
  parents = gap.shapes.to_h { [_1, gap.census.parents(_1).fetch("member")] }
  assert_equal [{"plan" => "basic", "status" => "closed"}, "missing"], parents.values.select { _1 == "missing" || _1["status"] == "closed" }.uniq
  Loan.delete_all
  Member.delete_all
  parents.sort_by { |_, parent| parent == "missing" ? 1 : 0 }.each do |shape, parent|
    member_id = parent == "missing" ? Member.unscoped.maximum(:id).to_i + 1 : Rowshape.plant(Member, member.merge(parent)).id
    Rowshape.plant(Loan, gap.census.row(shape).merge("member_id" => member_id))
  end
  assert_equal gap.shapes.sort_by(&:key), Rowshape.scan([Loan]).table("loans").counts.keys.sort_by(&:key)
end

  def test_children_false_counts_no_children
    file = Rowshape.scan([Member], children: false)
    assert_empty file.table("members").table.children
    assert file.table("members").counts.keys.none? { _1.to_h.key?("loans count") }
  end

  def test_the_table_the_scan_reads_from_the_models
    assert_equal [
      column("name", :string, max_length: 20),
      column("plan", :string, listed: %w[basic plus]),
      column("status", :string, listed: %w[active closed]),
      column("fines_cents", :integer, min: 0, max: 5000),
      column("preferences", :json),
      column("created_at", :time),
      column("updated_at", :time),
      column("deleted_at", :time)
    ], Rowshape::Source::ActiveRecord.table(Member).columns
    loans = Rowshape::Source::ActiveRecord.table(Loan, parent_columns: ["loans.member.deleted_at"])
    assert_equal %i[reference string integer boolean time time time time], loans.columns.map(&:kind)
    assert_equal [Rowshape::Parent.new(name: "member", foreign_key: "member_id", foreign_type: nil, columns: [
      column("plan", :string, listed: %w[basic plus]), column("status", :string, listed: %w[active closed]), column("deleted_at", :time)
    ])], loans.parents
  end

  def test_a_json_column_keeps_its_keys_only_where_the_scan_is_told_to
    preferences = ->(file) { file.table("members").counts.keys.map { _1.to_h["preferences"] }.sort }
    assert_equal ["nil", "nil", "nil", "object 1", "object 1", "object 2+"], preferences.(Rowshape.scan([Member]))
    kept = Rowshape.scan([Member], keys: ["members.preferences"])
    assert_equal ["nil", "nil", "nil", "object {language:string, newsletter:bool}", "object {newsletter:bool}", "object {newsletter:bool}"], preferences.(kept)
    assert kept.table("members").table.column("preferences").keys
  end

  # A validator that adds its message as the error's type would put the
  # name in the rule's class.
  def test_an_error_whose_type_is_its_message_is_invalid
    Member.find_by!(name: "Mei").update_columns(name: "admin")
    file = Rowshape.scan([Member])
    assert_equal ["name:invalid", "ok", "ok", "ok", "ok", "ok"], file.table("members").counts.keys.map(&:rule).sort
    refute_match(/admin|reserved/, file.to_json)
  end

  def test_keys_that_name_no_json_column_are_refused_before_any_row_is_read
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Member, Loan], keys: ["members.name", "loans.notes"]) }
    assert_equal "no JSON column members.name, loans.notes in members, loans", error.message
  end

  def test_the_scan_writes_nothing
    Member.after_find { update_columns(fines_cents: 1) }
    assert_raises(ActiveRecord::ReadOnlyError) { Rowshape.scan([Member]) }
  ensure
    Member.reset_callbacks(:find)
  end

  # The README's test: members of the copy's shapes, planted with as many
  # loans as each row says, against a total that today's loans keep at
  # zero or more. Seeded, so it fails on the same rows on every run.
  def borrowed_days_property(file, output)
    members, loans = Rowshape::Hegel.rows(file.table("members")), Rowshape::Hegel.rows(file.table("loans"))
    Hegel.test(output:, seed: 1, derandomize: true) do |tc|
      row = tc.draw(members)
      Member.transaction do
        member = Rowshape.plant(Member, row)
        row.children.fetch("loans").times do
          loan = tc.draw(loans)
          Rowshape.plant(Loan, loan.merge("member_id" => member.id))
        end
        assert_operator member.days_borrowed, :>=, 0
        raise ActiveRecord::Rollback
      end
    end
  end

  def test_planted_members_and_loans_fail_on_the_loan_returned_before_it_was_borrowed
    now = Rowshape.scan([Member, Loan])
    Library.legacy!
    prod = Rowshape.scan([Member, Loan])
    Member.delete_all
    Loan.delete_all
    borrowed_days_property(now, StringIO.new)
    output = StringIO.new
    failure = assert_raises(Minitest::Assertion) { borrowed_days_property(prod, output) }
    assert_equal "Expected -1.000011574074074 to be >= 0.", failure.message
    # Hash#inspect changed its spacing in Ruby 3.4, so the expected text is
    # an inspect of the same row.
    loan = {
      "member_id" => 1, "title" => "a a", "renewals" => 1, "lost" => false,
      "borrowed_at" => Time.utc(2000, 1, 2, 0, 0, 1), "returned_at" => Time.utc(2000, 1, 1),
      "created_at" => Time.utc(2000, 1, 2, 0, 0, 1), "updated_at" => Time.utc(2000, 1, 3, 0, 0, 2)
    }
    assert_includes output.string, "loan = #{loan.inspect}"
  end

  # Without the rule, the scan reads the values the driver hands over and
  # builds no record, so a callback that runs when a record is read does
  # not run. With it, each record is read as a find reads it.
  def test_a_scan_without_the_rule_builds_no_record
    Member.after_find { raise "read a record" }
    assert_equal Member.count, Rowshape.scan([Member], rule: false).table("members").rows
    error = assert_raises(RuntimeError) { Rowshape.scan([Member]) }
    assert_equal "read a record", error.message
  ensure
    Member.reset_callbacks(:find)
  end

  # Pages of one row each read every row once, in id order, with a gap in
  # the ids where a row was deleted.
  def test_the_scan_reads_every_row_once_in_pages
    Loan.where(title: "1984").delete_all
    titles = []
    Rowshape::Source::ActiveRecord.each_batch(Loan, records: false, size: 1) { |batch| titles.concat(batch.map { _1.attributes_before_type_cast.fetch("title") }) }
    assert_equal Loan.order(:id).pluck(:title), titles
  end

  def test_each_result_streams_ids_and_keys_in_id_order
    results = []
    Rowshape::Source::ActiveRecord.each_result(Loan, ->(batch) { batch.map { _1.record.title } }) { results << _1 }
    assert_equal [1, 2, 3, 4, 5], results.map { _1[:id] }
    assert_equal({table: "loans", id: 1, key: "Dune"}, results.first)
  end
end
