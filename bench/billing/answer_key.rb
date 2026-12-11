# frozen_string_literal: true

# The answer key of the billing stand-in: each kind of row generate.rb
# plants, the query that counts it in the copy afterwards, and the lines
# of `rowshape gaps` that show it, as features or as candidate pairs. The
# count comes from the rows, not from the rate the generator planted at,
# so the key holds what the copy holds. A kind with no line is one a shape
# cannot show, with the reason, and the line of `rowshape compare` that
# counts it instead.
module AnswerKey
  Kind = Data.define(:name, :table, :count, :lines, :compare, :why)

  KINDS = [
    Kind.new(name: "rows from before a NOT NULL", table: "invoices",
      count: "SELECT count(*) FROM invoices WHERE currency IS NULL",
      lines: ["invoices feature currency nil", "invoices feature rule currency:blank"], compare: ["invoices.currency not null"], why: nil),
    Kind.new(name: "rows from before a validation", table: "subscriptions",
      count: "SELECT count(*) FROM subscriptions WHERE quantity = 0",
      lines: ["subscriptions feature quantity <min", "subscriptions feature rule quantity:greater_than_or_equal_to"], compare: [], why: nil),
    Kind.new(name: "rows from before an enum value was removed", table: "line_items",
      count: "SELECT count(*) FROM line_items WHERE kind = 4",
      lines: ["line_items feature kind not listed", "line_items feature rule kind:inclusion"], compare: [], why: nil),
    Kind.new(name: "orphans after a hard delete", table: "line_items",
      count: "SELECT count(*) FROM line_items l WHERE NOT EXISTS (SELECT 1 FROM invoices v WHERE v.id = l.invoice_id)",
      lines: ["line_items feature invoice parent missing"], compare: ["line_items foreign key invoice_id"], why: nil),
    Kind.new(name: "orphans after a hard delete", table: "payments",
      count: "SELECT count(*) FROM payments p WHERE NOT EXISTS (SELECT 1 FROM invoices v WHERE v.id = p.invoice_id)",
      lines: ["payments feature invoice parent missing"], compare: [], why: nil),
    Kind.new(name: "active subscriptions of closed accounts", table: "subscriptions",
      count: "SELECT count(*) FROM subscriptions s JOIN accounts a ON a.id = s.account_id WHERE a.state = 'closed' AND s.state = 'active'",
      lines: ["subscriptions candidate pair account.state =closed + state =active"], compare: [], why: nil),
    Kind.new(name: "invoices paid before issued", table: "invoices",
      count: "SELECT count(*) FROM invoices WHERE paid_at < issued_at",
      lines: ["invoices feature issued_at <=> paid_at after"], compare: [], why: nil),
    Kind.new(name: "zero-item invoices", table: "invoices",
      count: "SELECT count(*) FROM invoices v WHERE NOT EXISTS (SELECT 1 FROM line_items l WHERE l.invoice_id = v.id)",
      lines: ["invoices candidate pair line_items count 0 + status =paid"], compare: [], why: nil),
    Kind.new(name: "duplicate unique rows", table: "invoices",
      count: "SELECT count(*) FROM invoices v WHERE number IS NOT NULL AND EXISTS (SELECT 1 FROM invoices w WHERE w.tenant_id = v.tenant_id AND w.number = v.number AND w.id <> v.id)",
      lines: [], compare: ["invoices uniqueness number", "invoices unique tenant_id, number"],
      why: "a shape is one row; that two rows share a number is a fact of the table, which verdicts counts"),
    Kind.new(name: "padded strings", table: "users",
      count: "SELECT count(*) FROM users WHERE name <> btrim(name)",
      lines: ["users feature name len 2+ [ascii space] pad"], compare: [], why: nil),
    Kind.new(name: "empty strings", table: "accounts",
      count: "SELECT count(*) FROM accounts WHERE name = ''",
      lines: ["accounts feature name empty", "accounts feature rule name:blank"], compare: [], why: nil),
    Kind.new(name: "numbers out of today's bounds", table: "coupons",
      count: "SELECT count(*) FROM coupons WHERE percent_off > 100",
      lines: ["coupons feature percent_off >max", "coupons feature rule percent_off:less_than_or_equal_to"], compare: [], why: nil),
    Kind.new(name: "numbers out of today's bounds", table: "line_items",
      count: "SELECT count(*) FROM line_items WHERE quantity > 100000",
      lines: ["line_items feature quantity >max", "line_items feature rule quantity:less_than_or_equal_to"], compare: [], why: nil),
    Kind.new(name: "a removed STI class", table: "plans",
      count: "SELECT count(*) FROM plans WHERE type = 'SeatPlan'",
      lines: ["plans feature type not listed", "plans feature rule raised ActiveRecord::SubclassNotFound"], compare: [], why: nil),
    Kind.new(name: "an unknown polymorphic type", table: "payments",
      count: "SELECT count(*) FROM payments WHERE source_type = 'Voucher'",
      lines: ["payments feature source parent unknown type"], compare: [], why: nil),
    Kind.new(name: "JSON of another type", table: "accounts",
      count: "SELECT count(*) FROM accounts WHERE jsonb_typeof(settings) = 'string'",
      lines: ["accounts feature settings string", "accounts feature rule settings:not_an_object"], compare: [], why: nil),
    Kind.new(name: "a validator that raises on old rows", table: "subscriptions",
      count: "SELECT count(*) FROM subscriptions WHERE current_period_end IS NULL",
      lines: ["subscriptions feature rule raised NoMethodError"], compare: [], why: nil),
    Kind.new(name: "a value in a validator's message", table: "invoices",
      count: "SELECT count(*) FROM invoices WHERE number LIKE 'INV-%'",
      lines: ["invoices feature rule number:invalid"], compare: [], why: nil),
    Kind.new(name: "rare: a period that ends before it starts", table: "line_items",
      count: "SELECT count(*) FROM line_items WHERE period_end < period_start",
      lines: ["line_items feature period_start <=> period_end after", "line_items feature rule period_end:before_start"], compare: [], why: nil),
    Kind.new(name: "rare: a unit price below zero", table: "line_items",
      count: "SELECT count(*) FROM line_items WHERE unit_amount_cents < 0",
      lines: ["line_items feature unit_amount_cents <min", "line_items feature rule unit_amount_cents:greater_than_or_equal_to"], compare: [], why: nil),
    Kind.new(name: "rare: a description longer than today's bound", table: "line_items",
      count: "SELECT count(*) FROM line_items WHERE length(description) > 200",
      lines: ["line_items feature description len >200 [ascii space]", "line_items feature rule description:too_long"], compare: [], why: nil)
  ].freeze

  # Each kind with the rows the copy holds of it.
  def self.counts(connection) = KINDS.map { [_1, connection.select_value(_1.count).to_i] }

  def self.print(connection, out: $stdout)
    counts(connection).each { |kind, count| out.puts format("%-48s %-14s %9d", kind.name, kind.table, count) }
  end
end
