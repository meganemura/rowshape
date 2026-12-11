# frozen_string_literal: true

# The library app one month on: plan lists gold, a member's fines may
# reach 9000, and a member has a nickname of at most 12 characters. Loans
# are as they were. It is the code of a later day, for the tests and the
# README's runs that compare files two versions of the code wrote. It
# replaces Member, so a process loads it after library.rb and runs no
# code of the month before.
Object.send(:remove_const, :Member)

class Member < ActiveRecord::Base
  has_many :loans
  enum :plan, {basic: "basic", plus: "plus", gold: "gold"}, validate: true
  enum :status, {active: "active", closed: "closed"}, validate: true
  # As in library.rb: MariaDB keeps a JSON column as text with a check.
  attribute :preferences, ActiveRecord::Type::Json.new
  validates :name, presence: true, length: {maximum: 20}
  validates :nickname, length: {maximum: 12}
  validates :fines_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 9000}
  validate { errors.add(:name, "#{name} is reserved") if RESERVED.include?(name) }
  normalizes :name, with: ->(name) { name.strip }

  RESERVED = %w[admin].freeze
end

module Library
  # What the month added to a copy: the column, and a gold member with
  # fines of 7000, a nickname, and a loan, as today's code makes them.
  def self.next!
    ActiveRecord::Base.connection.add_column(:members, :nickname, :string)
    Member.reset_column_information
    on(30) do
      ren = Member.create!(name: "Ren", plan: "gold", nickname: "ren", fines_cents: 7000, preferences: {"newsletter" => true})
      ren.loans.create!(title: "Momo")
    end
  end
end
