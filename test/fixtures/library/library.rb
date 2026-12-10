# frozen_string_literal: true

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
end

class Loan < ActiveRecord::Base
  belongs_to :member
  validates :title, presence: true, length: {maximum: 40}
  validates :renewals, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 3}

  def return! = update!(returned_at: Time.utc(2026, 12, 1))

  # Today a lost loan is never returned.
  def lose! = update!(lost: true)
end

module Library
  def self.create_schema
    ActiveRecord::Schema.verbose = false
    ActiveRecord::Schema.define do
      create_table :members do |t|
        t.string :name, null: false
        t.string :plan, null: false, default: "basic"
        t.integer :fines_cents, null: false, default: 0
        t.timestamps
      end
      create_table :loans do |t|
        t.references :member, null: false
        t.string :title, null: false
        t.integer :renewals, null: false, default: 0
        t.boolean :lost, null: false, default: false
        t.datetime :returned_at
        t.timestamps
      end
    end
  end

  def self.today!
    aki = Member.create!(name: "Aki", plan: "basic")
    haru = Member.create!(name: "ハル", plan: "plus", fines_cents: 120)
    sora = Member.create!(name: "Sora 2", plan: "basic", fines_cents: 5000)
    k = Member.create!(name: "k", plan: "plus", fines_cents: 1)
    Member.create!(name: "Mei", plan: "basic", fines_cents: 300)
    Member.create!(name: "りん", plan: "plus")
    aki.loans.create!(title: "Dune").return!
    aki.loans.create!(title: "砂の女", renewals: 3)
    haru.loans.create!(title: "1984", renewals: 1).lose!
    sora.loans.create!(title: "The Road", renewals: 2).return!
    k.loans.create!(title: "Kafka").lose!
  end

  # update_columns skips validations but still runs normalizes, so the
  # padded name goes in through SQL.
  def self.legacy!
    Member.find_by!(name: "Aki").then { |aki| Member.where(id: aki.id).update_all("name = name || ' '") }
    Member.find_by!(name: "ハル").update_columns(name: "")
    Member.find_by!(name: "Sora 2").update_columns(fines_cents: 9000)
    Member.find_by!(name: "k").update_columns(name: "n" * 25)
    Member.where(name: "Mei").update_all(plan: "gold")
    Loan.find_by!(title: "砂の女").update_columns(renewals: -1)
    Loan.find_by!(title: "Dune").update_columns(lost: true)
  end
end
