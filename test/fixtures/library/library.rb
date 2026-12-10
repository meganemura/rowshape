# frozen_string_literal: true

require "active_support/testing/time_helpers"

# An invented library app: members and their loans. Library.today! makes
# rows the way today's code does, through the models. Library.legacy!
# then leaves rows an older version could have written, each one a kind
# of row the models refuse or never make today.

class Member < ActiveRecord::Base
  has_many :loans
  enum :plan, {basic: "basic", plus: "plus"}, validate: true
  validates :name, presence: true, length: {maximum: 20}
  validates :fines_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 5000}
  normalizes :name, with: ->(name) { name.strip }

  def days_borrowed = loans.filter_map(&:days_out).sum
end

class Loan < ActiveRecord::Base
  belongs_to :member
  attribute :borrowed_at, default: -> { Time.current }
  validates :title, presence: true, length: {maximum: 40}
  validates :renewals, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 3}

  def return! = update!(returned_at: Time.current)

  # Today a lost loan is never returned.
  def lose! = update!(lost: true)

  # The days a returned loan was out. Today a loan is returned after it
  # was borrowed, so this is never below zero.
  def days_out = returned_at && (returned_at - borrowed_at) / 86_400
end

module Library
  extend ActiveSupport::Testing::TimeHelpers

  # Each step of today! runs on a day of its own, with the clock stopped,
  # so the order of two times in a row is the same on every run.
  FIRST_DAY = Time.utc(2026, 11, 2, 10)

  def self.create_schema
    ActiveRecord::Schema.verbose = false
    ActiveRecord::Schema.define do
      create_table :members do |t|
        t.string :name, null: false
        t.string :plan, null: false, default: "basic"
        t.integer :fines_cents, null: false, default: 0
        t.json :preferences
        t.timestamps
      end
      create_table :loans do |t|
        t.references :member, null: false
        t.string :title, null: false
        t.integer :renewals, null: false, default: 0
        t.boolean :lost, null: false, default: false
        t.datetime :borrowed_at, null: false
        t.datetime :returned_at
        t.timestamps
      end
    end
  end

  def self.on(day, &) = travel_to(FIRST_DAY + day * 86_400, &)

  def self.today!
    aki, haru, sora, k = on(0) do
      members = [
        Member.create!(name: "Aki", plan: "basic", preferences: {"newsletter" => true}),
        Member.create!(name: "ハル", plan: "plus", fines_cents: 120, preferences: {"language" => "ja", "newsletter" => false}),
        Member.create!(name: "Sora 2", plan: "basic", fines_cents: 5000),
        Member.create!(name: "k", plan: "plus", fines_cents: 1, preferences: {"newsletter" => false})
      ]
      Member.create!(name: "Mei", plan: "basic", fines_cents: 300)
      Member.create!(name: "りん", plan: "plus")
      members
    end
    loans = on(1) do
      [
        aki.loans.create!(title: "Dune"),
        aki.loans.create!(title: "砂の女", renewals: 3),
        haru.loans.create!(title: "1984", renewals: 1),
        sora.loans.create!(title: "The Road", renewals: 2),
        k.loans.create!(title: "Kafka")
      ]
    end
    on(15) do
      loans.values_at(0, 3).each(&:return!)
      loans.values_at(2, 4).each(&:lose!)
    end
  end

  # update_columns skips validations but still runs normalizes, so the
  # padded name goes in through SQL.
  def self.legacy!
    Member.find_by!(name: "Aki").then { |aki| Member.where(id: aki.id).update_all("name = name || ' '") }
    Member.find_by!(name: "ハル").update_columns(name: "")
    Member.find_by!(name: "Sora 2").update_columns(fines_cents: 9000)
    Member.find_by!(name: "k").update_columns(name: "n" * 25)
    Member.where(name: "Mei").update_all(plan: "gold")
    # An older version kept only the language, as a bare JSON string.
    Member.find_by!(name: "りん").update_columns(preferences: "ja")
    Loan.find_by!(title: "砂の女").update_columns(renewals: -1)
    Loan.find_by!(title: "Dune").update_columns(lost: true)
    Loan.find_by!(title: "The Road").then { |road| road.update_columns(returned_at: road.borrowed_at - 3 * 86_400) }
  end
end
