# frozen_string_literal: true

# The billing stand-in with stricter rules, the change rowshape verdicts
# and compare weigh before it ships. An invoice is paid on or after it was
# issued and its number is unique in its tenant by an index; a
# subscription keeps its period, and one of a closed account is not
# active; a line item's period ends on or after it starts. Its schema, in
# stricter_schema!, adds what the copy's database lacks: invoices.currency
# NOT NULL, a unique index on an invoice's tenant and number, a foreign key
# from a line item to its invoice, a check of a line item's quantity, and
# subscriptions.current_period_start NOT NULL. It replaces Invoice,
# Subscription, and LineItem, so a process loads it after billing.rb and
# runs no code of the rules before.
%i[Invoice Subscription LineItem].each { Object.send(:remove_const, _1) }

class Subscription < ApplicationRecord
  belongs_to :tenant
  belongs_to :account
  belongs_to :plan
  has_many :invoices
  has_many :usage_records
  has_many :subscription_events
  enum :state, {trialing: "trialing", active: "active", past_due: "past_due", canceled: "canceled", expired: "expired"}, validate: true
  validates :quantity, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 10_000}
  validates :started_at, :current_period_start, :current_period_end, presence: true
  validates :canceled_at, presence: true, if: -> { canceled? || expired? }
  validate { errors.add(:current_period_end, :before_start) if current_period_end && current_period_start && current_period_end < current_period_start }
  validate { errors.add(:state, :closed_account) if active? && account&.closed? }

  def cancel!(at: Time.current)
    from = state
    update!(state: "canceled", canceled_at: at)
    subscription_events.create!(from_state: from, to_state: "canceled", occurred_at: at)
  end

  def monthly_cents = plan.price_cents(quantity)
end

class Invoice < ApplicationRecord
  belongs_to :tenant
  belongs_to :account
  belongs_to :subscription, optional: true
  has_many :line_items
  has_many :payments
  has_many :credit_notes
  has_many :notes, as: :notable
  enum :status, {draft: "draft", open: "open", paid: "paid", void: "void", uncollectible: "uncollectible"}, validate: true
  validates :number, uniqueness: {scope: :tenant_id}, invoice_number: true, unless: :draft?
  validates :currency, presence: true
  validates :total_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0}
  validates :paid_at, comparison: {greater_than_or_equal_to: :issued_at}, if: -> { paid_at && issued_at }
end

class LineItem < ApplicationRecord
  belongs_to :tenant
  belongs_to :invoice
  enum :kind, {subscription: 0, usage: 1, one_off: 2, discount: 3}, validate: true
  validates :description, presence: true, length: {maximum: 200}
  validates :quantity, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 100_000}
  validates :unit_amount_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0}
  validates :period_end, comparison: {greater_than_or_equal_to: :period_start}, if: -> { period_end && period_start }
end

module Billing
  # The stricter rules' schema, on +database+, which it connects to: the
  # tables of billing.rb with the constraints above. A server keeps its
  # databases from one run to the next, and create_schema drops each table
  # with what names it, so the constraints are added again each time.
  def self.stricter_schema!(database)
    connect(database)
    create_schema
    ActiveRecord::Schema.define do
      change_column_null :invoices, :currency, false
      change_column_null :subscriptions, :current_period_start, false
      add_index :invoices, %i[tenant_id number], unique: true
      add_foreign_key :line_items, :invoices
      add_check_constraint :line_items, "quantity >= 1 AND quantity <= 100000", name: "line_item_quantity_in_range"
    end
  end
end
