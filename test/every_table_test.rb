# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/catalog"

# A shelf holds items through a join table, so has_and_belongs_to_many
# builds a join class of its own, which no code of the app names.
class Shelf < ActiveRecord::Base
  has_and_belongs_to_many :items
end

# A scan of many tables: every model of the app, tables with no model, and
# a table that cannot be read among the others.
class EveryTableTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    Catalog.create_schema
    Library.today!
    Catalog.today!
    Catalog.legacy!
  end

  def failed_tables = @failed_tables ||= []

  def failed = ->(name, error) { failed_tables << [name, error.class] }

  # The scan goes on past a table it cannot read, says which, and writes
  # the others. Without failed, the first such table stops it.
  def test_a_table_that_cannot_be_read_is_named_and_the_others_are_read
    file = Rowshape.scan([Visit, Member, Review], failed:)
    assert_equal [["visits", Rowshape::Error], ["reviews", ActiveRecord::StatementInvalid]], failed_tables
    assert_equal({"visits" => "Rowshape::Error", "reviews" => "ActiveRecord::StatementInvalid"}, file.unread)
    assert_equal Rowshape.scan([Member]).tables, file.tables
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Member, Visit]) }
    assert_equal "visits has no primary key, and a scan pages by it", error.message
  end

  # The rows read before an error are not the table, so the file keeps
  # none of them.
  def test_a_table_that_fails_midway_keeps_no_counts
    progress = ->(name, read) { raise "the connection was lost" if name == "loans" && read.positive? }
    file = Rowshape.scan([Member, Loan], batch: 2, progress:, failed:)
    assert_equal [["loans", RuntimeError]], failed_tables
    assert_equal({"loans" => "RuntimeError"}, file.unread)
    assert_equal Rowshape.scan([Member]).tables, file.tables
  end

  # The file names the table and the class of its error, and nothing of
  # the message, which a database fills with values of rows.
  def test_the_file_names_an_unread_table_by_its_error_alone
    file = Rowshape.scan([Visit, Member], failed:)
    assert_includes file.to_json, %("visits": {\n      "error": "Rowshape::Error"\n    }\n)
    read = Rowshape::ShapeFile.parse(file.to_json)
    assert_equal [file.tables, file.unread, file.to_json], [read.tables, read.unread, read.to_json]
    error = assert_raises(Rowshape::Error) { read.table("visits") }
    assert_equal "visits was not read: Rowshape::Error", error.message
  end

  # A merge is unread where any part is: the other parts' counts are of a
  # part of the table.
  def test_a_table_one_part_could_not_read_is_unread_in_the_merge
    Dir.mktmpdir("rowshape") do |dir|
      read, unread = File.join(dir, "read.json"), File.join(dir, "unread.json")
      Rowshape.scan([Member, Loan]).write(read)
      Rowshape::ShapeFile.new(tables: {}, unread: {"loans" => "RuntimeError"}).write(unread)
      merged = Rowshape.merge([read, unread])
      assert_equal [%w[members], {"loans" => "RuntimeError"}], [merged.tables.keys, merged.unread]
      assert_equal merged.to_json, Rowshape.merge([unread, read]).to_json
    end
  end

  # A refusal of the arguments stops the scan before any row is read,
  # whatever failed says: here cards, whose key is text, would be read
  # first.
  def test_arguments_a_table_cannot_take_stop_the_scan_before_any_row
    progress = ->(name, _) { flunk "read #{name}" }
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Card, Member], from: "x", progress:, failed:) }
    assert_equal "members.id is an integer, and x is none", error.message
    error = assert_raises(Rowshape::Error) { Rowshape.scan([Card, Member], keys: ["members.nothing"], progress:, failed:) }
    assert_equal "no JSON column members.nothing in cards, members", error.message
    assert_empty failed_tables
  end

  # A key of a table that could not be read is not refused: the table's
  # error says more.
  def test_a_key_of_an_unread_table_is_not_refused
    file = Rowshape.scan([Visit, Member], keys: ["visits.member_id", "members.preferences"], failed:)
    assert_equal({"visits" => "Rowshape::Error"}, file.unread)
    assert file.table("members").table.column("preferences").keys
  end

  # A table with no model is read as the database declares it: no
  # reference the code declares, no rule, no children, and a type column
  # that is only text.
  def test_a_table_with_no_model_is_read_as_the_database_declares_it
    fines = Rowshape.scan([], tables: ["legacy_fines"]).table("legacy_fines")
    assert_equal [%w[member_id reference], %w[cents integer], %w[reason string]], fines.table.columns.map { [_1.name, _1.kind.to_s] }
    assert_equal [[], []], [fines.table.children, fines.table.parents]
    assert_equal [%w[member_id set], %w[cents 2+], ["reason", "len 2+ [ascii]"]], fines.counts.keys.min_by(&:key).key
    items = Rowshape.scan([], tables: ["items"]).table("items")
    assert_equal [:string, nil], [items.table.column("type").kind, items.table.column("type").listed]
    assert_equal 5, items.rows
  end

  # A reply to a review, in a copy that lacks the reviews table. A reply
  # read with every parent missing would be a shape that no row has, on
  # every row, so the replies are not read, and named with the error that
  # reading the parent's table raised.
  class Reply < ActiveRecord::Base
    belongs_to :review
  end

  def test_a_table_whose_parent_cannot_be_read_is_named_with_the_error
    ActiveRecord::Schema.define { create_table(:replies, force: true) { _1.references :review } }
    Reply.reset_column_information
    Rowshape.plant(Reply, {"review_id" => 1})
    file = Rowshape.scan([Reply, Member], failed:)
    assert_equal [[["replies", ActiveRecord::StatementInvalid]], {"replies" => "ActiveRecord::StatementInvalid"}], [failed_tables, file.unread]
    assert_equal Rowshape.scan([Member]).tables, file.tables
    assert_equal 1, Rowshape.scan([Reply], parents: false).table("replies").rows
  end

  # A table is read once, by the first model of it.
  def test_a_table_is_read_once_by_the_first_model_of_it
    assert_equal 5, Rowshape.scan([Item, Book]).table("items").rows
    assert_equal Rowshape.scan([Member]).tables, Rowshape.scan([Member], tables: ["members"]).tables
  end

  # Every model whose table a scan can read, each table once, by the
  # first model of it by name: a table of several classes by its base
  # class, and no join class, and no model the scan made. Other tests
  # define models of their own, such as one more of members.
  def test_every_model_is_each_table_once_by_the_model_that_reads_it_whole
    Rowshape::Source::ActiveRecord.anonymous("legacy_fines")
    models = Rowshape::Source::ActiveRecord.models
    names, tables = models.map(&:name), models.map(&:table_name)
    assert_equal [names.sort, tables.uniq], [names, tables]
    assert_equal %w[cards holds items loans members reviews shelves visits], (tables & %w[cards holds items items_shelves legacy_fines loans members reviews shelves visits]).sort
    assert_equal %w[Item], names & %w[Book Disc Item]
  end
end
