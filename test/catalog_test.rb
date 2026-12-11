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
    assert_equal [%w[nil holder:blank,kind:inclusion], %w[set ok]], shapes(Card, "cards").map { _1.values_at("holder", "rule") }.uniq
  end

  # A hold, keyed by two columns, reads each of its parents. An item is
  # found whatever its class, and its type is a state as any listed
  # column is, so the hold of an item of a class the code lacks is a
  # shape of its own. A card is found by its number, a key of text: a
  # hold whose card is gone has it missing, and one whose card was
  # canceled has it hidden, since Card's default scope leaves the card
  # out of hold.card. The card's kind is encrypted, so it is no state,
  # though the code lists the kinds, and named, it is only there or not,
  # a hidden card's too.
  def test_a_hold_reads_its_parents_whatever_their_key_or_class
    parents = Rowshape::Source::ActiveRecord.table(Hold).parents
    assert_equal [%w[member member_id plan status], %w[item item_id type], %w[card card_number]], parents.map { [_1.name, _1.foreign_key, *_1.columns.map(&:name)] }
    assert_equal [
      ["present", "=Book", "hidden"],
      ["present", "=Book", "present"],
      ["present", "=Disc", "missing"],
      ["present", "nil", "present"],
      ["present", "not listed", "present"]
    ], shapes(Hold, "holds").map { _1.values_at("item parent", "item.type", "card parent") }.uniq.sort
    named = Rowshape.scan([Hold], parent_columns: ["holds.card.kind"]).table("holds")
    assert_equal [:other, nil], named.table.parents.fetch(2).columns.map { [_1.kind, _1.listed] }.fetch(0)
    assert_equal [%w[hidden nil], %w[missing n/a], %w[present set]], named.counts.keys.map { _1.to_h.values_at("card parent", "card.kind") }.uniq.sort
  end

  # The skill's way with a hold on an item of a class the code lacks:
  # plant each parent from its table's smallest row with the line's
  # state put in, then the hold with its keys on them. No find of Item
  # can read an item of type a, so it reads back as the table's columns,
  # with the key the hold points at. The hold reads back as its shape.
  def test_a_hold_on_an_item_of_a_class_the_code_lacks_plants_after_its_parents
    prod = Rowshape.scan([Member, Item, Card, Hold])
    holds = prod.table("holds")
    shape = holds.counts.keys.find { _1.to_h["item.type"] == "not listed" }
    parents = holds.parents(shape)
    assert_equal({"type" => "a"}, parents.fetch("item"))
    least = ->(table) { prod.table(table).smallest_rows.values.first }
    Hold.delete_all
    member = Rowshape.plant(Member, least.("members").merge(parents.fetch("member")))
    item = Rowshape.plant(Item, least.("items").merge(parents.fetch("item")))
    card = Rowshape.plant(Card, least.("cards").merge(parents.fetch("card"), "member_id" => member.id, "number" => "T-1"))
    Rowshape.plant(Hold, holds.row(shape).merge("member_id" => member.id, "item_id" => item.id, "card_number" => card.id))
    assert_equal ["a", [shape]], [item["type"], Rowshape.scan([Hold]).table("holds").counts.keys]
  end

  # The skill's way with a hold whose card the code cannot see: the line
  # says the card is hidden and holds no column of the scope, so the test
  # plants the card from its table's smallest row with the line's state
  # put in and sets what Card's default scope reads, then the hold on it.
  # The code reads no card, and the hold reads back as its shape.
  def test_a_hold_on_a_hidden_card_plants_the_card_and_hides_it
    prod = Rowshape.scan([Member, Item, Card, Hold])
    holds = prod.table("holds")
    shape = holds.counts.keys.find { _1.to_h["card parent"] == "hidden" }
    parents = holds.parents(shape)
    assert_equal Rowshape::Parent::Hidden.new(state: {}), parents.fetch("card")
    assert_equal %({"member":{"plan":"plus","status":"active"},"item":{"type":"Book"},"card":{"hidden":{}}}), Rowshape.json(parents)
    least = ->(table) { prod.table(table).smallest_rows.values.first }
    Hold.delete_all
    member = Rowshape.plant(Member, least.("members").merge(parents.fetch("member")))
    item = Rowshape.plant(Item, least.("items").merge(parents.fetch("item")))
    card = Rowshape.plant(Card, least.("cards").merge(parents.fetch("card").state, "member_id" => member.id, "number" => "T-1", "canceled_at" => Time.current))
    hold = Rowshape.plant(Hold, holds.row(shape).merge("member_id" => member.id, "item_id" => item.id, "card_number" => card.id))
    assert_nil Hold.find(hold.id).card
    assert_equal [shape], Rowshape.scan([Hold]).table("holds").counts.keys
  end

  # A pickup names its hold by both columns of the hold's key. One query
  # per batch finds a parent by one column, so such a belongs_to is not
  # followed, and the pickup has no hold parent.
  class Pickup < ActiveRecord::Base
    belongs_to :hold, foreign_key: %i[member_id item_id]
  end

  def test_a_foreign_key_of_several_columns_is_not_followed
    ActiveRecord::Schema.define { create_table(:pickups, force: true) { _1.integer :member_id, :item_id } }
    Pickup.reset_column_information
    assert_equal [%w[member_id reference], %w[item_id reference]], Rowshape::Source::ActiveRecord.table(Pickup).columns.map { [_1.name, _1.kind.to_s] }
    assert_empty Rowshape::Source::ActiveRecord.table(Pickup).parents
  end

  # A serialized column is the text the database holds: the class of the
  # text its coder wrote, not of the value the model reads back.
  def test_a_serialized_column_is_the_text_the_database_holds
    assert_equal %w[len\ 2+\ [ascii] nil nil nil nil], shapes(Item, "items").map { _1.fetch("tags") }.sort
    assert_equal :string, Rowshape::Source::ActiveRecord.table(Item).column("tags").kind
  end
end
