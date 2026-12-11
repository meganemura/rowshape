# frozen_string_literal: true

require_relative "test_helper"

class PlansTest < ActiveSupport::TestCase
  test "a flat plan costs its amount for each unit" do
    assert_equal 7500, make_plan(tenant: make_tenant).price_cents(3)
  end

  test "a metered plan names its unit" do
    refute MeteredPlan.new(tenant: make_tenant, name: "Scale 1", amount_cents: 10).valid?
    assert_equal "seat", make_plan(tenant: make_tenant, kind: MeteredPlan).unit_name
  end

  test "a tiered plan costs the unit price of the tier the quantity falls in" do
    plan = make_plan(tenant: make_tenant, kind: TieredPlan, interval: "year")
    assert_equal 4500, plan.price_cents(5)
    assert_equal 35_000, plan.price_cents(50)
  end

  test "a plan keeps its features as a list" do
    plan = make_plan(tenant: make_tenant, features: %w[api sso])
    assert_equal %w[api sso], plan.reload.features
  end
end

class SubscriptionsTest < ActiveSupport::TestCase
  test "a trial becomes active" do
    subscription = make_subscription(state: "trialing", trial_ends_at: NOW + 14 * 86_400)
    subscription.update!(state: "active")
    assert_predicate subscription, :active?
  end

  test "canceling keeps an event" do
    subscription = make_subscription
    subscription.cancel!(at: NOW + 86_400)
    assert_equal %w[active canceled], subscription.subscription_events.pick(:from_state, :to_state)
  end

  test "a renewal moves the period by its length" do
    subscription = make_subscription
    subscription.renew!
    assert_equal NOW + 60 * 86_400, subscription.current_period_end
  end

  test "a quantity is at least 1" do
    refute make_subscription.tap { _1.quantity = 0 }.valid?
  end

  test "a canceled subscription says when" do
    refute make_subscription.tap { _1.state = "canceled" }.valid?
  end

  test "the monthly amount is the plan's price of the quantity" do
    assert_equal 12_500, make_subscription(quantity: 5).monthly_cents
  end

  test "a subscription past due" do
    assert_predicate make_subscription(state: "past_due"), :past_due?
  end

  test "an expired subscription ended" do
    subscription = make_subscription(state: "expired", canceled_at: NOW, ended_at: NOW + 86_400)
    assert_predicate subscription, :expired?
  end
end
