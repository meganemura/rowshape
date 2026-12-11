# frozen_string_literal: true

require_relative "library"

# The library's catalog: the tables a scan of a whole app meets beyond
# members and loans. Items are one table of several classes, a card is
# keyed by its number and holds its holder's name encrypted, a hold is
# keyed by its member and item together, a visit has no key at all, no
# model reads legacy_fines any more, and the copy was restored from a
# backup older than the reviews table.

class Item < ActiveRecord::Base
  serialize :tags, coder: JSON
  validates :title, presence: true
end

class Book < Item
  validates :pages, numericality: {only_integer: true, greater_than: 0}
end

class Disc < Item
  validates :minutes, numericality: {only_integer: true, greater_than: 0}
end

class Card < ActiveRecord::Base
  self.primary_key = "number"
  belongs_to :member
  encrypts :holder
  validates :holder, presence: true
end

class Hold < ActiveRecord::Base
  self.primary_key = %w[member_id item_id]
  belongs_to :member
  belongs_to :item
end

class Visit < ActiveRecord::Base
  belongs_to :member
end

class Review < ActiveRecord::Base
end

module Catalog
  # Invented keys, so the tests can write encrypted cards. The app's own
  # environment configures none, as a copy read on a machine without the
  # app's credentials has none.
  KEYS = {primary_key: "k" * 32, deterministic_key: "d" * 32, key_derivation_salt: "s" * 32}.freeze

  def self.create_schema
    ActiveRecord::Schema.verbose = false
    ActiveRecord::Schema.define do
      create_table :items, force: true do |t|
        t.string :type
        t.string :title, null: false
        t.integer :pages
        t.integer :minutes
        t.text :tags
      end
      create_table :cards, id: false, force: true do |t|
        t.string :number, primary_key: true
        t.references :member, null: false
        t.string :holder
      end
      create_table :holds, primary_key: %i[member_id item_id], force: true do |t|
        t.integer :member_id, null: false
        t.integer :item_id, null: false
        t.datetime :placed_at, null: false
      end
      create_table :visits, id: false, force: true do |t|
        t.references :member, null: false
        t.datetime :at, null: false
      end
      create_table :legacy_fines, force: true do |t|
        t.integer :member_id, null: false
        t.integer :cents, null: false
        t.string :reason
      end
    end
  end

  # Rows the way today's code makes them, after Library.today!.
  def self.today!
    ActiveRecord::Encryption.configure(**KEYS)
    Library.on(2) do
      items = [
        Book.create!(title: "Dune", pages: 412, tags: ["sf", "desert"]),
        Book.create!(title: "砂の女", pages: 256),
        Disc.create!(title: "Kind of Blue", minutes: 46),
        Item.create!(title: "Map of the town")
      ]
      Member.order(:id).each_with_index do |member, at|
        Card.create!(number: format("C-%04d", at + 1), member:, holder: member.name)
        Hold.create!(member:, item: items.fetch(at % items.size), placed_at: Time.current)
        Visit.create!(member:, at: Time.current)
      end
    end
    ActiveRecord::Base.with_connection do |connection|
      connection.execute("INSERT INTO legacy_fines (member_id, cents, reason) VALUES (1, 50, 'late'), (2, 120, NULL)")
    end
  end

  # Rows an older version left: an item of a class the code no longer
  # has, a book of no pages, and a card whose holder was never written.
  def self.legacy!
    ActiveRecord::Base.with_connection do |connection|
      connection.execute("INSERT INTO items (type, title) VALUES ('Scroll', 'The Sutra')")
    end
    Book.find_by!(title: "Dune").update_columns(pages: 0)
    Card.find("C-0002").update_columns(holder: nil)
  end
end
