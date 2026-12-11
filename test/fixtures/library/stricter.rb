# frozen_string_literal: true

# The library app with stricter rules, the change rowshape verdicts and
# compare weigh before it ships. A member must have preferences, owes at
# most 200 in fines, and has a name no other member has in any case; a
# loan whose renewals an older version left below zero reads as renewed
# none; and a member holds one item at a time. Its schema, in
# stricter_schema!, adds what the copy's database lacks: preferences NOT
# NULL, a unique index on a member's name and on a hold's member, a check
# of renewals, and a foreign key from a loan to its member. It replaces
# Member, Loan, and Hold, so a process loads it after catalog.rb and runs
# no code of the rules before.
%i[Member Loan Hold].each { Object.send(:remove_const, _1) }

class Member < ActiveRecord::Base
  has_many :loans
  enum :plan, {basic: "basic", plus: "plus"}, validate: true
  enum :status, {active: "active", closed: "closed"}, validate: true
  # As in library.rb: MariaDB keeps a JSON column as text with a check.
  attribute :preferences, ActiveRecord::Type::Json.new
  validates :name, presence: true, length: {maximum: 20}, uniqueness: {case_sensitive: false}
  validates :fines_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 200}
  validates :preferences, presence: true
  validate { errors.add(:name, "#{name} is reserved") if RESERVED.include?(name) }
  normalizes :name, with: ->(name) { name.strip }

  RESERVED = %w[admin].freeze
end

class Loan < ActiveRecord::Base
  belongs_to :member
  attribute :borrowed_at, default: -> { Time.current }
  # An older version could leave renewals below zero; today such a loan
  # reads as renewed none before it is checked.
  before_validation { self.renewals = 0 if renewals&.negative? }
  validates :title, presence: true, length: {maximum: 40}
  validates :renewals, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 3}
end

class Hold < ActiveRecord::Base
  self.primary_key = %w[member_id item_id]
  belongs_to :member
  belongs_to :item
  belongs_to :card, foreign_key: :card_number, optional: true
  validates :member_id, uniqueness: true
end

module Library
  # The stricter rules' schema, on +database+, which it connects to: the
  # tables of library.rb and catalog.rb, with the constraints above. A
  # server keeps its databases from one test to the next, and refuses to
  # drop members while a foreign key of loans names it, so that goes first.
  def self.stricter_schema!(database)
    begin
      ActiveRecord::Base.establish_connection(config(database))
      ActiveRecord::Base.with_connection { |connection| connection.remove_foreign_key(:loans, :members, if_exists: true) if connection.table_exists?(:loans) }
    rescue ActiveRecord::NoDatabaseError
      nil
    end
    connect(database)
    Catalog.create_schema
    ActiveRecord::Schema.define do
      change_column_null :members, :preferences, false
      add_index :members, :name, unique: true
      add_index :holds, :member_id, unique: true
      add_check_constraint :loans, "renewals >= 0 AND renewals <= 3", name: "renewals_in_range"
      add_foreign_key :loans, :members
    end
  end
end
