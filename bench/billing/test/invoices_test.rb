# frozen_string_literal: true

require_relative "test_helper"

class InvoicesTest < ActiveSupport::TestCase
  test "a draft has one line for its subscription" do
    invoice = make_invoice
    assert_predicate invoice, :draft?
    assert_equal ["subscription"], invoice.line_items.pluck(:kind)
  end

  test "finalizing numbers the invoice in its tenant" do
    invoice = make_invoice
    invoice.finalize!(at: NOW)
    assert_match(/\A#{invoice.tenant_id}-\d{6}\z/o, invoice.number)
    assert_equal invoice.line_items.sum(:amount_cents), invoice.total_cents
  end

  test "two invoices of a tenant have two numbers" do
    subscription = make_subscription
    numbers = 2.times.map { make_invoice(subscription:).tap { _1.finalize!(at: NOW) }.number }
    assert_equal 2, numbers.uniq.size
  end

  test "an empty draft cannot be finalized" do
    subscription = make_subscription
    invoice = Invoice.create!(tenant: subscription.tenant, account: subscription.account, subscription:, currency: "USD")
    assert_raises(ActiveRecord::RecordInvalid) { invoice.finalize!(at: NOW) }
  end

  test "paying keeps a payment and marks the invoice paid" do
    invoice = make_paid_invoice
    assert_predicate invoice, :paid?
    assert_equal [invoice.total_cents], invoice.payments.pluck(:amount_cents)
  end

  test "the days to pay" do
    assert_equal 1, make_paid_invoice.days_to_pay
  end

  test "the average line" do
    invoice = make_paid_invoice
    assert_equal invoice.total_cents, invoice.average_line_cents
  end

  test "a void invoice" do
    invoice = make_invoice.tap { _1.finalize!(at: NOW) }
    invoice.void!(at: NOW + 86_400)
    assert_predicate invoice, :void?
  end

  test "an invoice nobody paid" do
    invoice = make_invoice.tap { _1.finalize!(at: NOW) }
    invoice.update!(status: "uncollectible", memo: "PO 4411")
    DunningAttempt.create!(tenant: invoice.tenant, invoice:, attempt: 3, result: "failed", attempted_at: NOW + 40 * 86_400)
    assert_equal 1, invoice.reload.status == "uncollectible" ? 1 : 0
  end

  test "a number of another form is refused" do
    invoice = make_invoice.tap { _1.finalize!(at: NOW) }
    invoice.number = "INV-1"
    refute invoice.valid?
  end

  test "a usage line, and its period" do
    invoice = make_invoice
    line = invoice.line_items.create!(tenant: invoice.tenant, kind: "usage", description: "API calls × 3", quantity: 300, unit_amount_cents: 2,
      amount_cents: 600, period_start: NOW, period_end: NOW + 30 * 86_400)
    assert_equal 30, line.period_days
  end

  test "a discount line takes off" do
    invoice = make_invoice
    invoice.line_items.create!(tenant: invoice.tenant, kind: "discount", description: "Discount 10%", quantity: 1, unit_amount_cents: 250,
      amount_cents: -250, period_start: NOW, period_end: NOW + 30 * 86_400)
    invoice.finalize!(at: NOW)
    assert_equal 2250, invoice.total_cents
  end

  test "a one-off line" do
    invoice = make_invoice
    invoice.line_items.create!(tenant: invoice.tenant, kind: "one_off", description: "Setup fee", quantity: 1, unit_amount_cents: 5000,
      amount_cents: 5000, period_start: NOW, period_end: NOW)
    assert_equal 2, invoice.line_items.count
  end
end

class PaymentsTest < ActiveSupport::TestCase
  test "a card pays" do
    assert_equal "visa card", make_paid_invoice.payments.first.source_label
  end

  test "a bank transfer pays" do
    invoice = make_invoice.tap { _1.finalize!(at: NOW) }
    invoice.pay!(make_bank_transfer(account: invoice.account), at: NOW + 3 * 86_400)
    assert_equal "bank transfer", invoice.payments.first.source_label
  end

  test "a refund of a payment" do
    payment = make_paid_invoice.payments.first
    Refund.create!(tenant: payment.tenant, payment:, amount_cents: payment.amount_cents, reason: "requested", refunded_at: NOW + 5 * 86_400)
    payment.update!(status: "refunded")
    assert_predicate payment, :refunded?
  end

  test "a failed payment" do
    invoice = make_invoice.tap { _1.finalize!(at: NOW) }
    payment = Payment.create!(tenant: invoice.tenant, invoice:, source: make_card(account: invoice.account), amount_cents: 100, status: "failed", failure_code: "card_declined")
    assert_predicate payment, :failed?
  end

  test "a credit note of a paid invoice" do
    invoice = make_paid_invoice
    CreditNote.create!(tenant: invoice.tenant, invoice:, amount_cents: 100, reason: "goodwill", issued_at: NOW + 7 * 86_400)
    assert_equal 1, invoice.credit_notes.count
  end

  test "a dispute of a payment" do
    payment = make_paid_invoice.payments.first
    Dispute.create!(tenant: payment.tenant, payment:, reason: "fraud")
    assert_equal 1, Dispute.where(payment:).count
  end
end
