# frozen_string_literal: true

require_relative "test_helper"

class CouponsTest < ActiveSupport::TestCase
  test "a percentage coupon" do
    coupon = Coupon.create!(tenant: make_tenant, code: "SPRING", percent_off: 20, duration: "once")
    assert_equal 200, coupon.discount_cents(1000)
  end

  test "an amount coupon takes off at most the amount" do
    coupon = Coupon.create!(tenant: make_tenant, code: "WELCOME", amount_off_cents: 500, duration: "forever", redeem_by: NOW + 90 * 86_400)
    assert_equal 300, coupon.discount_cents(300)
  end

  test "a redemption" do
    account = make_account
    coupon = Coupon.create!(tenant: account.tenant, code: "TEAM", percent_off: 10, duration: "repeating")
    CouponRedemption.create!(tenant: account.tenant, coupon:, account:, redeemed_at: NOW)
    assert_equal 1, coupon.coupon_redemptions.count
  end

  test "a percentage is at most 100" do
    refute Coupon.new(tenant: make_tenant, code: "ALL", percent_off: 101).valid?
  end
end

class AroundTest < ActiveSupport::TestCase
  test "usage of a metric" do
    subscription = make_subscription
    UsageRecord.create!(tenant: subscription.tenant, subscription:, metric: "api_calls", quantity: 1200, recorded_at: NOW)
    assert_equal 1200, subscription.usage_records.sum(:quantity)
  end

  test "a token is revoked" do
    token = ApiToken.create!(tenant: make_tenant, name: "ci", token_digest: "d", last_used_at: NOW, revoked_at: NOW + 86_400)
    assert_predicate token, :revoked?
    assert_match(/\A\h{8}-/, token.id)
  end

  test "a webhook is delivered" do
    endpoint = WebhookEndpoint.create!(tenant: make_tenant, url: "https://hooks.example.test/1")
    WebhookDelivery.create!(tenant: endpoint.tenant, webhook_endpoint: endpoint, event_type: "invoice.paid", status_code: 200, attempts: 1, delivered_at: NOW)
    assert_equal 1, endpoint.webhook_deliveries.count
  end

  test "a note on an account" do
    account = make_account
    Note.create!(tenant: account.tenant, notable: account, body: "Called about the invoice.")
    assert_equal 1, account.notes.count
  end

  test "an audit event of a user" do
    user = make_user(tenant: make_tenant)
    AuditEvent.create!(tenant: user.tenant, user:, action: "user.signed_in", payload: {"source" => "dashboard"}, created_at: NOW)
    assert_equal 1, AuditEvent.where(user:).count
  end

  test "an export runs" do
    export = Export.create!(tenant: make_tenant, kind: "invoices", requested_at: NOW)
    export.update!(status: "done", finished_at: NOW + 120)
    assert_predicate export, :status_done?
  end

  test "an address" do
    account = make_account
    assert Address.create!(tenant: account.tenant, account:, line1: "12 Main St", city: "Lisbon", postal_code: "01000", country: "PT")
  end

  test "a tax rate" do
    assert TaxRate.create!(tenant: make_tenant, country: "DE", percentage: 19)
  end

  test "an inactive product is out of every query" do
    product = Product.create!(tenant: make_tenant, name: "Seats", sku: "SKU-1")
    product.update!(active: false)
    assert_nil Product.find_by(id: product.id)
  end
end
