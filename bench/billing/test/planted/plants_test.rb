# frozen_string_literal: true

# Five rows of gaps of the copy at --scale 1 --seed 1, each planted as
# step 5 of rowshape's skill plants a row: the JSON of a `row` line of
# `rowshape gaps`, pasted as it printed, with each reference pointed at a
# row the test made. Each test shows what today's code does with the row.
# They load app_helper and not the recorder, so loop.rb runs them apart
# from the suite whose shapes it records.
require_relative "../app_helper"
require "rowshape"
require "json"

class PlantsTest < ActiveSupport::TestCase
  # subscriptions candidate pair account.state =closed + canceled_at nil
  ACTIVE_OF_CLOSED = JSON.parse('{"tenant_id":1,"account_id":1,"plan_id":1,"state":"active","quantity":2,"started_at":"2000-01-01T00:00:00Z","trial_ends_at":null,"current_period_start":"2000-01-03T00:00:02Z","current_period_end":"2000-01-04T00:00:03Z","canceled_at":null,"ended_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}')

  # payments feature invoice parent missing
  PAID_FOR_NOTHING = JSON.parse('{"tenant_id":1,"invoice_id":1,"source_type":"aa","source_id":1,"status":"succeeded","amount_cents":2,"failure_code":null,"paid_at":"2000-01-01T00:00:00Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}')

  # plans feature type not listed
  REMOVED_PLAN = JSON.parse('{"tenant_id":1,"type":"a","name":"a 0","interval":"month","amount_cents":1,"unit_name":null,"features":"aa","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}')

  # memberships feature access =viewer
  VIEWER = JSON.parse('{"tenant_id":1,"access":"viewer","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}')

  # line_items feature invoice parent missing
  ORPHAN_ITEM = JSON.parse('{"tenant_id":1,"invoice_id":1,"kind":4,"description":"ああ","quantity":2,"unit_amount_cents":1,"amount_cents":2,"period_start":"2000-01-01T00:00:00Z","period_end":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}')

  # The line's parents={"account":{"state":"closed",...}}: the account is
  # made through the model, closed, and the subscription planted under it.
  test "an invoice is drafted for an active subscription of a closed account" do
    account = make_account(state: "closed")
    subscription = Rowshape.plant(Subscription, ACTIVE_OF_CLOSED.merge("tenant_id" => account.tenant_id, "account_id" => account.id, "plan_id" => make_plan(tenant: account.tenant).id))
    invoice = Invoice.draft_for(subscription, at: NOW)
    assert_predicate subscription, :valid?
    assert_predicate invoice, :persisted?
    assert_predicate invoice.account, :closed?
  end

  # The line's parents={"invoice":"missing","source":{}}: the key names no
  # invoice, and the source, whose type the line fills with "aa", is a
  # card the test made.
  test "a payment of an invoice that is gone cannot be refunded" do
    account = make_account
    payment = Rowshape.plant(Payment, PAID_FOR_NOTHING.merge("tenant_id" => account.tenant_id, "invoice_id" => Invoice.unscoped.maximum(:id).to_i + 1,
      "source_type" => "Card", "source_id" => make_card(account:).id))
    assert_nil payment.invoice
    error = assert_raises(ActiveRecord::RecordInvalid) { payment.update!(status: "refunded") }
    assert_equal [{error: :blank}], error.record.errors.details[:invoice]
  end

  # A row whose type names no class of the code is given back as a record
  # of the table's columns, with the key the subscription points at.
  test "a subscription of a plan of a removed class cannot be priced" do
    account = make_account
    plan = Rowshape.plant(Plan, REMOVED_PLAN.merge("tenant_id" => account.tenant_id))
    refute_kind_of Plan, plan
    subscription = Rowshape.plant(Subscription, ACTIVE_OF_CLOSED.merge("tenant_id" => account.tenant_id, "account_id" => account.id, "plan_id" => plan.id))
    assert_raises(ActiveRecord::SubclassNotFound) { subscription.monthly_cents }
  end

  # A line holds no column of the key, and the key of memberships is its
  # account and its user, which the database does not make.
  test "a membership is planted by its key of two columns and read back by it" do
    account = make_account(state: "closed")
    user = make_user(tenant: account.tenant, role: "owner")
    error = assert_raises(ActiveRecord::NotNullViolation) do
      Membership.transaction(requires_new: true) { Rowshape.plant(Membership, VIEWER.merge("tenant_id" => account.tenant_id)) }
    end
    assert_match(/account_id/, error.message)
    membership = Rowshape.plant(Membership, VIEWER.merge("tenant_id" => account.tenant_id, "account_id" => account.id, "user_id" => user.id))
    assert_equal [account.id, user.id], membership.id
    assert_predicate membership, :viewer?
    assert_equal [membership], user.memberships.to_a
  end

  # The stricter schema adds the foreign key from a line item to its
  # invoice. Added here inside the test's transaction, it refuses the row
  # production holds: the key came after the row, so the row is a data
  # fix, and a migration that adds the key fails on production.
  test "the foreign key the stricter schema adds refuses a line item whose invoice is gone" do
    tenant = make_tenant
    row = ORPHAN_ITEM.merge("tenant_id" => tenant.id, "invoice_id" => Invoice.unscoped.maximum(:id).to_i + 1)
    item = LineItem.transaction(requires_new: true) { Rowshape.plant(LineItem, row) }
    assert_nil item.invoice
    assert_nil item.kind
    ActiveRecord::Base.connection.add_foreign_key(:line_items, :invoices, validate: false)
    assert_raises(ActiveRecord::InvalidForeignKey) do
      LineItem.transaction(requires_new: true) { Rowshape.plant(LineItem, row.merge("invoice_id" => row["invoice_id"] + 1)) }
    end
  end
end
