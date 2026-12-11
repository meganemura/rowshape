# frozen_string_literal: true

require_relative "test_helper"

class AccountsTest < ActiveSupport::TestCase
  test "a new account is active and has no subscriptions" do
    account = make_account
    assert_predicate account, :active?
    assert_empty account.subscriptions
  end

  test "closing an account cancels the subscriptions it has" do
    subscription = make_subscription
    subscription.account.close!(at: NOW)
    assert_predicate subscription.reload, :canceled?
    assert_predicate subscription.account, :closed?
  end

  test "a discarded account is out of every query" do
    account = make_account(state: "closed")
    account.discard!(at: NOW)
    assert_nil Account.find_by(id: account.id)
    assert Account.unscoped.find(account.id)
  end

  test "an account of an enterprise tenant is suspended by hand" do
    account = make_account(tenant: make_tenant(tier: "enterprise"), currency: "EUR")
    account.update!(state: "suspended")
    assert_predicate account, :suspended?
  end

  test "settings are an object" do
    refute make_account.tap { _1.settings = "net30" }.valid?
  end

  test "a currency is one the code lists" do
    refute make_account.tap { _1.currency = "XXX" }.valid?
  end

  test "an account with no settings is valid" do
    assert_predicate make_account(settings: nil, currency: "JPY"), :valid?
  end
end

class UsersTest < ActiveSupport::TestCase
  test "an email is kept stripped, in lower case, and encrypted" do
    user = make_user(tenant: make_tenant, email: " Aki@Example.TEST ")
    assert_equal "aki@example.test", user.reload.email
    refute_includes User.connection.select_value("SELECT email FROM users WHERE id = #{user.id}"), "aki@"
  end

  test "initials" do
    assert_equal "AS", make_user(tenant: make_tenant).initials
  end

  test "an owner is one role of three" do
    assert_predicate make_user(tenant: make_tenant, role: "owner"), :owner?
  end

  test "a user opens an account through a membership" do
    account = make_account
    user = make_user(tenant: account.tenant, last_sign_in_at: NOW)
    Membership.create!(tenant: account.tenant, account:, user:, access: "billing")
    assert_equal "billing", Membership.find([account.id, user.id]).access
  end

  test "a user can open two accounts" do
    tenant = make_tenant
    user = make_user(tenant:, role: "admin")
    2.times { Membership.create!(tenant:, account: make_account(tenant:), user:, access: "editor") }
    assert_equal 2, user.memberships.count
  end
end
