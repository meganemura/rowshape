# frozen_string_literal: true

require "active_record"

# An invented subscription-billing service, the stand-in for a copy of an
# enterprise's production database: tenants and their accounts, users,
# plans, subscriptions, invoices and their line items, payments, and the
# tables around them that ten years of a service leave. These are its
# models as today's code declares them. It holds the awkward parts a long
# lived Rails app has, each listed in bench/billing/README.md: a soft
# delete and a default scope, an encrypted and normalized column, a table
# of several classes, a polymorphic parent, a key of two columns, a uuid
# key, a serialized column, an integer enum, a JSON column whose keys each
# tenant chooses, a custom validator that puts a value in its message, a
# validator that raises on old rows, and a uniqueness validator with a
# scope that no index backs. No gem but ActiveRecord: no Rails, so the
# scan's --all finds the models by ActiveRecord::Base.descendants.

# A Rails app has required every belongs_to since Rails 5, through the
# defaults its config loads; plain ActiveRecord does not, so the stand-in
# says so itself, before any model names a parent.
ActiveRecord::Base.belongs_to_required_by_default = true

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true
end

class Tenant < ApplicationRecord
  has_many :accounts
  enum :tier, {standard: "standard", enterprise: "enterprise"}, validate: true
  validates :name, presence: true
  validates :slug, presence: true, format: {with: /\A[a-z0-9-]+\z/}
end

class Account < ApplicationRecord
  # A closed account is discarded, not deleted: its invoices keep it.
  default_scope { where(deleted_at: nil) }
  belongs_to :tenant
  has_many :subscriptions
  has_many :invoices
  has_many :memberships
  has_many :notes, as: :notable
  enum :state, {active: "active", suspended: "suspended", closed: "closed"}, validate: true
  validates :name, presence: true, length: {maximum: 120}
  validates :currency, inclusion: {in: %w[USD EUR JPY GBP]}
  # Each tenant names the keys of its own settings, so the code knows no
  # list of them, only that they are an object.
  validate { errors.add(:settings, :not_an_object) unless settings.nil? || settings.is_a?(Hash) }

  def display_name = name.presence || "Account #{id}"

  def close!(at: Time.current)
    transaction do
      subscriptions.where(state: %w[trialing active past_due]).find_each { _1.cancel!(at:) }
      update!(state: "closed")
    end
  end

  def discard!(at: Time.current) = update!(deleted_at: at)
end

class User < ApplicationRecord
  belongs_to :tenant
  has_many :memberships
  encrypts :email, deterministic: true
  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :name, with: ->(name) { name.strip }
  enum :role, {member: 0, admin: 1, owner: 2}, validate: true
  validates :name, presence: true, length: {maximum: 80}
  validates :email, presence: true

  def initials = name.split.map { _1[0] }.join.upcase
end

# A user's access to an account, keyed by the two.
class Membership < ApplicationRecord
  self.primary_key = %w[account_id user_id]
  belongs_to :tenant
  belongs_to :account
  belongs_to :user
  enum :access, {viewer: "viewer", editor: "editor", billing: "billing"}, validate: true
end

class Plan < ApplicationRecord
  belongs_to :tenant
  has_many :subscriptions
  has_many :plan_tiers
  serialize :features, coder: JSON
  enum :interval, {month: "month", year: "year"}, validate: true
  validates :name, presence: true
  validates :amount_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 10_000_000}

  def price_cents(quantity) = amount_cents * quantity
end

class FlatPlan < Plan
end

class MeteredPlan < Plan
  validates :unit_name, presence: true

  def price_cents(quantity) = amount_cents * quantity
end

class TieredPlan < Plan
  validate { errors.add(:plan_tiers, :blank) if plan_tiers.empty? }

  def price_cents(quantity)
    tier = plan_tiers.order(:up_to).find { quantity <= _1.up_to } || plan_tiers.max_by(&:up_to)
    tier.unit_amount_cents * quantity
  end
end

class PlanTier < ApplicationRecord
  belongs_to :plan
  validates :up_to, numericality: {only_integer: true, greater_than: 0}
end

class Product < ApplicationRecord
  default_scope { where(active: true) }
  belongs_to :tenant
  validates :name, presence: true
  validates :sku, presence: true, length: {maximum: 32}
end

class TaxRate < ApplicationRecord
  belongs_to :tenant
  validates :country, presence: true, length: {is: 2}
end

class Subscription < ApplicationRecord
  belongs_to :tenant
  belongs_to :account
  belongs_to :plan
  has_many :invoices
  has_many :usage_records
  has_many :subscription_events
  enum :state, {trialing: "trialing", active: "active", past_due: "past_due", canceled: "canceled", expired: "expired"}, validate: true
  validates :quantity, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 10_000}
  validates :started_at, presence: true
  validates :canceled_at, presence: true, if: -> { canceled? || expired? }
  # Every subscription today has a period. Rows from before periods were
  # kept have none, and this raises on them.
  validate { errors.add(:current_period_end, :before_start) if current_period_end < current_period_start }

  def cancel!(at: Time.current)
    from = state
    update!(state: "canceled", canceled_at: at)
    subscription_events.create!(from_state: from, to_state: "canceled", occurred_at: at)
  end

  def renew!(at: current_period_end)
    length = current_period_end - current_period_start
    update!(current_period_start: at, current_period_end: at + length)
  end

  def monthly_cents = plan.price_cents(quantity)
end

class SubscriptionEvent < ApplicationRecord
  belongs_to :subscription
  validates :to_state, inclusion: {in: Subscription.states.values}
end

class InvoiceNumberValidator < ActiveModel::EachValidator
  # The message holds the number, so a person who reads the error sees
  # which one. The scan writes such an error as invalid.
  def validate_each(record, attribute, value)
    record.errors.add(attribute, "#{value} is not a number of the form <tenant>-<sequence>") unless value.to_s.match?(/\A\d+-\d{6,}\z/)
  end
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
  # No index backs it: the table grew before anyone added one.
  validates :number, uniqueness: {scope: :tenant_id}, invoice_number: true, unless: :draft?
  validates :currency, presence: true
  validates :total_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0}

  def self.draft_for(subscription, at: Time.current)
    invoice = create!(tenant: subscription.tenant, account: subscription.account, subscription:, status: "draft", currency: subscription.account.currency, total_cents: 0, created_at: at)
    invoice.line_items.create!(tenant: subscription.tenant, kind: "subscription", description: subscription.plan.name, quantity: subscription.quantity,
      unit_amount_cents: subscription.plan.amount_cents, amount_cents: subscription.monthly_cents,
      period_start: subscription.current_period_start, period_end: subscription.current_period_end)
    invoice
  end

  def finalize!(at: Time.current)
    raise ActiveRecord::RecordInvalid, self if line_items.empty?

    sequence = Invoice.unscoped.where(tenant_id:).where.not(number: nil).count + 1
    update!(status: "open", number: format("%d-%06d", tenant_id, sequence), issued_at: at, due_at: at + 30 * 86_400, total_cents: line_items.sum(:amount_cents).clamp(0, nil))
  end

  def pay!(source, at: Time.current)
    transaction do
      payments.create!(tenant:, source:, amount_cents: total_cents, status: "succeeded", paid_at: at)
      update!(status: "paid", paid_at: at)
    end
  end

  def void!(at: Time.current) = update!(status: "void", voided_at: at)

  # The days from issue to payment. Today an invoice is paid after it is
  # issued, so this is never below zero.
  def days_to_pay = paid_at && issued_at && ((paid_at - issued_at) / 86_400).floor

  def average_line_cents = total_cents / line_items.count
end

class LineItem < ApplicationRecord
  belongs_to :tenant
  belongs_to :invoice
  # 4 was adjustment, which credit notes replaced.
  enum :kind, {subscription: 0, usage: 1, one_off: 2, discount: 3}, validate: true
  validates :description, presence: true, length: {maximum: 200}
  validates :quantity, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 100_000}
  validates :unit_amount_cents, numericality: {only_integer: true, greater_than_or_equal_to: 0}
  validate { errors.add(:period_end, :before_start) if period_end && period_start && period_end < period_start }

  def period_days = ((period_end - period_start) / 86_400).round
end

class Card < ApplicationRecord
  belongs_to :tenant
  belongs_to :account
  has_many :payments, as: :source
  validates :brand, inclusion: {in: %w[visa mastercard amex other]}
  validates :exp_month, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 12}

  def label = "#{brand} card"
end

class BankTransfer < ApplicationRecord
  belongs_to :tenant
  belongs_to :account
  has_many :payments, as: :source
  validates :reference, presence: true

  def label = "bank transfer"
end

class Payment < ApplicationRecord
  belongs_to :tenant
  belongs_to :invoice
  belongs_to :source, polymorphic: true
  has_many :refunds
  enum :status, {pending: "pending", succeeded: "succeeded", failed: "failed", refunded: "refunded"}, validate: true
  validates :amount_cents, numericality: {only_integer: true, greater_than: 0}

  def source_label = source.label
end

class Refund < ApplicationRecord
  belongs_to :tenant
  belongs_to :payment
  validates :reason, inclusion: {in: %w[duplicate fraudulent requested]}
  validates :amount_cents, numericality: {only_integer: true, greater_than: 0}
end

class CreditNote < ApplicationRecord
  belongs_to :tenant
  belongs_to :invoice
  validates :amount_cents, numericality: {only_integer: true, greater_than: 0}
end

class Coupon < ApplicationRecord
  belongs_to :tenant
  has_many :coupon_redemptions
  enum :duration, {once: "once", repeating: "repeating", forever: "forever"}, validate: true
  validates :code, presence: true, uniqueness: {scope: :tenant_id}
  validates :percent_off, numericality: {only_integer: true, greater_than: 0, less_than_or_equal_to: 100}, allow_nil: true

  def discount_cents(amount_cents) = percent_off ? amount_cents * percent_off / 100 : [amount_off_cents.to_i, amount_cents].min
end

class CouponRedemption < ApplicationRecord
  belongs_to :tenant
  belongs_to :coupon
  belongs_to :account
end

class Address < ApplicationRecord
  belongs_to :tenant
  belongs_to :account
  validates :line1, :city, presence: true
  validates :country, presence: true, length: {is: 2}
end

class UsageRecord < ApplicationRecord
  belongs_to :tenant
  belongs_to :subscription
  validates :metric, inclusion: {in: %w[api_calls storage_gb seats]}
  validates :quantity, numericality: {only_integer: true, greater_than_or_equal_to: 0}
end

class ApiToken < ApplicationRecord
  belongs_to :tenant
  validates :name, presence: true

  def revoked? = !revoked_at.nil?
end

class WebhookEndpoint < ApplicationRecord
  belongs_to :tenant
  has_many :webhook_deliveries
  validates :url, presence: true, format: {with: %r{\Ahttps://}}
end

class WebhookDelivery < ApplicationRecord
  belongs_to :tenant
  belongs_to :webhook_endpoint
  validates :attempts, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 10}
end

class Note < ApplicationRecord
  belongs_to :tenant
  belongs_to :notable, polymorphic: true
  validates :body, presence: true
end

class AuditEvent < ApplicationRecord
  belongs_to :tenant
  belongs_to :user, optional: true
  validates :action, presence: true
end

class Export < ApplicationRecord
  belongs_to :tenant
  enum :kind, {invoices: "invoices", payments: "payments", usage: "usage"}, validate: true
  enum :status, {queued: "queued", running: "running", done: "done", failed: "failed"}, validate: true, prefix: true
end

class DunningAttempt < ApplicationRecord
  belongs_to :tenant
  belongs_to :invoice
  validates :result, inclusion: {in: %w[retried failed recovered]}
  validates :attempt, numericality: {only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 8}
end

# A dispute of a payment. The table came after the backup the copy was
# restored from.
class Dispute < ApplicationRecord
  belongs_to :tenant
  belongs_to :payment
end

module Billing
  # Invented keys, the app's credentials on the machine that holds the
  # copy, so a scan can read an encrypted email as the app does.
  KEYS = {primary_key: "p" * 32, deterministic_key: "d" * 32, key_derivation_salt: "s" * 32}.freeze

  # The settings establish_connection takes for +database+ on the Postgres
  # server ROWSHAPE_DATABASE_URL names, as the gem's own tests name one.
  def self.config(database) = {adapter: "postgresql", url: ENV.fetch("ROWSHAPE_DATABASE_URL"), database:}

  def self.establish(database)
    ActiveRecord::Encryption.configure(**KEYS)
    ActiveRecord::Base.establish_connection(config(database))
  end

  # Connects to +database+, made first where the server lacks it.
  def self.connect(database)
    establish(database)
    ActiveRecord::Base.with_connection(&:verify!)
  rescue ActiveRecord::NoDatabaseError
    ActiveRecord::Base.establish_connection(config("postgres"))
    ActiveRecord::Base.with_connection { _1.create_database(database) }
    establish(database)
  end

  # Every table of today's code, empty. The copy was restored from a
  # backup older than the disputes table, so copy: true leaves it out.
  def self.create_schema(copy: false)
    ActiveRecord::Schema.verbose = false
    ActiveRecord::Schema.define do
      enable_extension "pgcrypto"
      create_table :tenants, force: :cascade do |t|
        t.string :name, null: false
        t.string :slug, null: false
        t.string :tier, null: false, default: "standard"
        t.timestamps
      end
      create_table :accounts, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :name, null: false
        t.string :state, null: false, default: "active"
        t.string :currency, null: false, default: "USD"
        t.jsonb :settings
        t.timestamps
        t.datetime :deleted_at
      end
      create_table :users, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :name, null: false
        t.string :email
        t.integer :role, null: false, default: 0
        t.datetime :last_sign_in_at
        t.timestamps
      end
      create_table :memberships, primary_key: %i[account_id user_id], force: :cascade do |t|
        t.bigint :account_id, null: false
        t.bigint :user_id, null: false
        t.references :tenant, null: false
        t.string :access, null: false, default: "viewer"
        t.timestamps
      end
      create_table :plans, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :type
        t.string :name, null: false
        t.string :interval, null: false, default: "month"
        t.integer :amount_cents, null: false, default: 0
        t.string :unit_name
        t.text :features
        t.timestamps
      end
      create_table :plan_tiers, force: :cascade do |t|
        t.references :plan, null: false
        t.integer :up_to, null: false
        t.integer :unit_amount_cents, null: false
      end
      create_table :products, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :name, null: false
        t.string :sku, null: false
        t.boolean :active, null: false, default: true
        t.timestamps
      end
      create_table :tax_rates, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :country, null: false
        t.string :region
        t.decimal :percentage, precision: 5, scale: 2, null: false
        t.timestamps
      end
      create_table :subscriptions, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :account, null: false
        t.references :plan, null: false
        t.string :state, null: false, default: "trialing"
        t.integer :quantity, null: false, default: 1
        t.datetime :started_at
        t.datetime :trial_ends_at
        t.datetime :current_period_start
        t.datetime :current_period_end
        t.datetime :canceled_at
        t.datetime :ended_at
        t.timestamps
      end
      create_table :subscription_events, force: :cascade do |t|
        t.references :subscription, null: false
        t.string :from_state
        t.string :to_state, null: false
        t.datetime :occurred_at, null: false
      end
      create_table :invoices, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :account, null: false
        t.references :subscription
        t.string :number
        t.string :status, null: false, default: "draft"
        t.string :currency
        t.integer :total_cents, null: false, default: 0
        t.text :memo
        t.datetime :issued_at
        t.datetime :due_at
        t.datetime :paid_at
        t.datetime :voided_at
        t.timestamps
      end
      create_table :line_items, force: :cascade do |t|
        t.references :tenant, null: false, index: false
        t.references :invoice, null: false
        t.integer :kind, null: false, default: 0
        t.string :description, null: false
        t.integer :quantity, null: false, default: 1
        t.integer :unit_amount_cents, null: false, default: 0
        t.integer :amount_cents, null: false, default: 0
        t.datetime :period_start
        t.datetime :period_end
        t.timestamps
      end
      create_table :cards, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :account, null: false
        t.string :brand, null: false
        t.integer :exp_month, null: false
        t.integer :exp_year, null: false
        t.string :fingerprint
        t.timestamps
      end
      create_table :bank_transfers, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :account, null: false
        t.string :reference, null: false
        t.datetime :received_at
        t.timestamps
      end
      create_table :payments, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :invoice, null: false
        t.references :source, polymorphic: true, null: false
        t.string :status, null: false, default: "pending"
        t.integer :amount_cents, null: false
        t.string :failure_code
        t.datetime :paid_at
        t.timestamps
      end
      create_table :refunds, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :payment, null: false
        t.integer :amount_cents, null: false
        t.string :reason, null: false
        t.datetime :refunded_at, null: false
      end
      create_table :credit_notes, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :invoice, null: false
        t.integer :amount_cents, null: false
        t.string :reason
        t.datetime :issued_at, null: false
      end
      create_table :coupons, force: :cascade do |t|
        t.references :tenant, null: false, index: false
        t.string :code, null: false
        t.integer :percent_off
        t.integer :amount_off_cents
        t.string :duration, null: false, default: "once"
        t.datetime :redeem_by
        t.timestamps
        t.index %i[tenant_id code], unique: true
      end
      create_table :coupon_redemptions, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :coupon, null: false
        t.references :account, null: false
        t.datetime :redeemed_at, null: false
      end
      create_table :addresses, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :account, null: false
        t.string :line1, null: false
        t.string :city, null: false
        t.string :postal_code
        t.string :country, null: false
        t.timestamps
      end
      create_table :usage_records, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :subscription, null: false
        t.string :metric, null: false
        t.integer :quantity, null: false
        t.datetime :recorded_at, null: false
      end
      create_table :api_tokens, id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :name, null: false
        t.string :token_digest, null: false
        t.datetime :last_used_at
        t.datetime :revoked_at
        t.timestamps
      end
      create_table :webhook_endpoints, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :url, null: false
        t.boolean :enabled, null: false, default: true
        t.timestamps
      end
      create_table :webhook_deliveries, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :webhook_endpoint, null: false
        t.string :event_type, null: false
        t.integer :status_code
        t.integer :attempts, null: false, default: 1
        t.datetime :delivered_at
      end
      create_table :notes, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :notable, polymorphic: true, null: false
        t.text :body, null: false
        t.timestamps
      end
      create_table :audit_events, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :user
        t.string :action, null: false
        t.jsonb :payload
        t.datetime :created_at, null: false
      end
      create_table :exports, force: :cascade do |t|
        t.references :tenant, null: false
        t.string :kind, null: false
        t.string :status, null: false, default: "queued"
        t.datetime :requested_at, null: false
        t.datetime :finished_at
      end
      create_table :dunning_attempts, force: :cascade do |t|
        t.references :tenant, null: false
        t.references :invoice, null: false
        t.integer :attempt, null: false
        t.string :result, null: false
        t.datetime :attempted_at, null: false
      end
      # Charges from before invoices; no model reads them any more.
      create_table :legacy_charges, force: :cascade do |t|
        t.bigint :tenant_id, null: false
        t.bigint :account_id, null: false
        t.integer :amount_cents, null: false
        t.string :memo
        t.datetime :charged_at
      end
      unless copy
        create_table :disputes, force: :cascade do |t|
          t.references :tenant, null: false
          t.references :payment, null: false
          t.string :reason
          t.timestamps
        end
      end
    end
  end
end
