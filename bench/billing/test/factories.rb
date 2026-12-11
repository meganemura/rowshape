# frozen_string_literal: true

# The billing suite's factories: small helpers that build each row through
# its model with the values today's code gives it, and take any attribute
# a test wants otherwise. No factory gem: an app of this age often has
# helpers like these.
module Factories
  NOW = Time.utc(2026, 11, 2, 10)

  # The seeds db/seeds.rb would load: one tenant with its plans.
  def self.seed!
    tenant = Tenant.create!(name: "Seed Tenant", slug: "seed-tenant")
    FlatPlan.create!(tenant:, name: "Starter 1", amount_cents: 1000)
  end

  def sequence = @sequence = (@sequence || 0) + 1

  def make_tenant(**attributes) = Tenant.create!({name: "Harbor Works", slug: "harbor-works-#{sequence}"}.merge(attributes))

  def make_account(tenant: make_tenant, **attributes)
    Account.create!({tenant:, name: "Maple Labs", currency: "USD", settings: {"invoice_footer" => "Thank you"}}.merge(attributes))
  end

  def make_user(tenant:, **attributes) = User.create!({tenant:, name: "Aki Sato", email: "aki#{sequence}@example.test"}.merge(attributes))

  def make_plan(tenant:, kind: FlatPlan, **attributes)
    plan = kind.new({tenant:, name: "Team 2", amount_cents: 2500}.merge(attributes))
    plan.unit_name ||= "seat" if plan.is_a?(MeteredPlan)
    [[10, 900], [100, 700]].each { |up_to, cents| plan.plan_tiers.build(up_to:, unit_amount_cents: cents) } if plan.is_a?(TieredPlan)
    plan.save!
    plan
  end

  def make_subscription(account: make_account, plan: make_plan(tenant: account.tenant), **attributes)
    Subscription.create!({tenant: account.tenant, account:, plan:, state: "active", quantity: 1, started_at: NOW,
      current_period_start: NOW, current_period_end: NOW + 30 * 86_400}.merge(attributes))
  end

  def make_invoice(subscription: make_subscription) = Invoice.draft_for(subscription, at: NOW)

  def make_card(account:) = Card.create!(tenant: account.tenant, account:, brand: "visa", exp_month: 4, exp_year: 2030, fingerprint: "f#{sequence}")

  def make_bank_transfer(account:) = BankTransfer.create!(tenant: account.tenant, account:, reference: "BT#{sequence}", received_at: NOW)

  def make_paid_invoice(subscription: make_subscription)
    invoice = make_invoice(subscription:)
    invoice.finalize!(at: NOW)
    invoice.pay!(make_card(account: invoice.account), at: NOW + 86_400)
    invoice
  end
end
