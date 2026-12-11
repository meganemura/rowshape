# frozen_string_literal: true

require "test_helper"
require "active_record"
require_relative "fixtures/library/catalog"

# The scan of the tables of the library's catalog: one table of several
# classes, an encrypted column, and a serialized one.
class CatalogTest < Minitest::Test
  def setup
    Library.connect(Library.database("test"))
    Catalog.create_schema
    Library.today!
    Catalog.today!
    Catalog.legacy!
  end

  def shapes(model, name) = Rowshape.scan([model]).table(name).counts.keys.map(&:to_h).sort_by(&:to_a)

  # The inheritance column lists the names of the classes the code
  # defines. Each row is read as its own class, so a book of no pages is
  # refused by the validation only books have, and a row of a class the
  # code no longer has is not listed, with what a find of it raises.
  def test_a_table_of_several_classes_reads_each_row_as_its_class
    assert_equal %w[Item Book Disc], Rowshape::Source::ActiveRecord.table(Item).column("type").listed
    assert_equal [
      ["=Book", "0", "pages:greater_than"],
      ["=Book", "2+", "ok"],
      ["=Disc", "nil", "ok"],
      ["nil", "nil", "ok"],
      ["not listed", "nil", "raised ActiveRecord::SubclassNotFound"]
    ], shapes(Item, "items").map { _1.values_at("type", "pages", "rule") }.sort
    assert_equal ["=Book", "=Book", "=Disc", "nil", "not listed"], Rowshape.scan([Item], rule: false).table("items").counts.keys.map { _1.to_h.fetch("type") }.sort
  end

  # results reads the rows the scan reads, so it names the row that no
  # record can be built from, with its verdict, where the records it built
  # stopped at that row.
  def test_results_names_the_row_of_a_class_the_code_lacks
    results = []
    function = Rowshape.features(Rowshape::Source::ActiveRecord.table(Item))
    Rowshape::Source::ActiveRecord.each_result(Item, function) { results << _1 }
    scroll = Item.unscoped.where(type: "Scroll").pick(:id)
    assert_equal Item.unscoped.order(:id).ids, results.map { _1[:id] }
    assert_equal ["not listed", "raised ActiveRecord::SubclassNotFound"],
      results.find { _1[:id] == scroll }[:key].to_h { [_1.column, _1.klass] }.values_at("type", "rule")
  end

  # The id of a row whose key is several columns is the key's values.
  def test_results_gives_each_column_of_a_key
    results = []
    table = Rowshape::Source::ActiveRecord.table(Hold)
    Rowshape::Source::ActiveRecord.each_result(Hold, Rowshape.features(table, lookup: Rowshape::Source::ActiveRecord.lookup(Hold, table.parents))) { results << _1 }
    assert_equal Hold.order(:member_id, :item_id).pluck(:member_id, :item_id), results.map { _1[:id] }
  end

  # Ciphertext says nothing of the value, so an encrypted column is only
  # there or not, and its class needs no key. With the key, the rule reads
  # the holder as the app does. Without it, see ScanCLITest.
  def test_an_encrypted_column_is_there_or_not
    assert_equal :other, Rowshape::Source::ActiveRecord.table(Card).column("holder").kind
    assert_equal [%w[nil holder:blank], %w[set ok]], shapes(Card, "cards").map { _1.values_at("holder", "rule") }.uniq
  end

  # A serialized column is the text the database holds: the class of the
  # text its coder wrote, not of the value the model reads back.
  def test_a_serialized_column_is_the_text_the_database_holds
    assert_equal %w[len\ 2+\ [ascii] nil nil nil nil], shapes(Item, "items").map { _1.fetch("tags") }.sort
    assert_equal :string, Rowshape::Source::ActiveRecord.table(Item).column("tags").kind
  end
end
