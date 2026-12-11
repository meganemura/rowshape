# frozen_string_literal: true

require "test_helper"
require "active_record"
require "tmpdir"
require_relative "fixtures/library/catalog"

# What a scan leaves out when the person names it in except: no class of
# it in a shape, no name of it in the file, and no feature that reads it.
class ExceptTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    Catalog.create_schema
    Library.today!
    Catalog.today!
    Library.legacy!
  end

  def scan(*models, **options) = Rowshape.scan(models, **options)

  def names(census) = census.counts.keys.flat_map { |shape| shape.features.map(&:column) }.uniq

  # A column left out takes its orders with the other times, and the
  # validation errors of the column, which the rule would name.
  def test_a_column_left_out_is_in_no_shape_and_its_name_is_not_in_the_file
    file = scan(Member, Loan, except: %w[members.deleted_at members.name])
    json = file.to_json
    refute_includes json, "deleted_at"
    refute_includes json, "[\"name\","
    assert_equal ["plan", "status", "fines_cents", "preferences", "created_at", "updated_at", "loans count", "rule"], names(file.table("members"))
    assert_equal scan(Loan).table("loans"), file.table("loans")
  end

  # A merge adds counts of the same classes only, so parts that left out
  # other names are refused, by the columns that differ.
  def test_parts_that_left_out_other_names_do_not_merge
    Dir.mktmpdir("rowshape") do |dir|
      paths = [%w[members.name], []].each_with_index.map do |except, at|
        File.join(dir, "#{at}.json").tap { scan(Member, except:).write(_1) }
      end
      error = assert_raises(Rowshape::Error) { Rowshape.merge(paths) }
      assert_match(/\Amembers differs: columns /, error.message)
    end
  end

  # The foreign key is what a parent's lookup and a child count both read.
  def test_a_foreign_key_left_out_takes_the_parent_and_the_child_count_that_read_it
    file = scan(Member, Loan, except: %w[loans.member_id])
    assert_empty file.table("loans").table.parents
    assert_empty file.table("members").table.children
    refute_includes file.to_json, "member_id"
  end

  def test_an_association_left_out_takes_only_its_own_feature
    file = scan(Member, Loan, except: %w[members.loans])
    assert_empty file.table("members").table.children
    assert_equal ["member"], file.table("loans").table.parents.map(&:name)
    file = scan(Member, Loan, except: %w[loans.member])
    assert_equal ["loans"], file.table("members").table.children
    assert_empty file.table("loans").table.parents
  end

  # A table left out is not read, and neither is a count of its rows or a
  # parent in it. One the copy lacks is no error.
  def test_a_table_left_out_takes_the_features_that_read_it
    file = scan(Member, Loan, Review, except: %w[loans reviews])
    assert_equal ["members"], file.tables.keys
    assert_empty file.unread
    assert_empty file.table("members").table.children
    assert_empty scan(Loan, except: %w[members]).table("loans").table.parents
  end

  # A parent's state is a column of the parent's own table, so it is left
  # out by that name, with the column, or by its name in the child alone.
  def test_a_parent_state_left_out_by_either_name
    file = scan(Member, Loan, except: %w[members.plan])
    assert_nil file.table("members").table.column("plan")
    assert_equal ["status"], file.table("loans").table.parents.first.columns.map(&:name)
    file = scan(Member, Loan, except: %w[loans.member.plan])
    refute_nil file.table("members").table.column("plan")
    assert_equal ["status"], file.table("loans").table.parents.first.columns.map(&:name)
    refute_includes names(file.table("loans")), "member.plan"
  end

  # A misspelt name would leave the column in the file, so it stops the
  # scan before any row is read. A name of a table a model names, or of a
  # column of a table an association reads, names something.
  def test_a_name_that_names_nothing_is_refused_before_any_row_is_read
    read = []
    error = assert_raises(Rowshape::Error) do
      scan(Member, Loan, except: %w[members.nickname loans.membr items loans.title], progress: ->(name, _) { read << name })
    end
    assert_equal "no table, column, or association members.nickname, loans.membr, items to leave out of members, loans", error.message
    assert_empty read
    assert_equal ["member"], scan(Loan, except: %w[members.name]).table("loans").table.parents.map(&:name)
  end

  # A card's holder is encrypted: a team can keep even its classes in the
  # copy. A table can go whole, even one that cannot be read.
  def test_every_model_but_the_ones_left_out
    file = scan(Card, Hold, Item, Loan, Member, Review, Visit, except: %w[holds visits reviews cards.holder])
    assert_equal %w[cards items loans members], file.tables.keys.sort
    assert_empty file.unread
    assert_nil file.table("cards").table.column("holder")
  end

  # The checkpoint of a scan keeps the columns it read, so a scan that
  # leaves out other names does not go on from it.
  def test_a_place_kept_by_a_scan_that_left_out_other_names_is_refused
    Dir.mktmpdir("rowshape") do |dir|
      checkpoint = Rowshape::Checkpoint.new(File.join(dir, "file.checkpoint"))
      stop = ->(name, read) { raise Interrupt if name == "members" && read > 2 }
      assert_raises(Interrupt) { scan(Member, checkpoint:, batch: 2, progress: stop) }
      error = assert_raises(Rowshape::Error) { scan(Member, checkpoint:, except: %w[members.name]) }
      assert_match(/\A#{Regexp.escape(checkpoint.path)}\/members\.json is the place of a scan of other columns/, error.message)
    end
  end
end
