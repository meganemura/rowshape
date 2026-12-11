# frozen_string_literal: true

# Writes the billing stand-in's copy of production into a Postgres
# database: about 14 million rows at --scale 1, 10 million of them line
# items, the kinds of row today's code makes and the rows ten years of
# older code, imports, and hand fixes left, each kind planted on purpose
# and counted afterwards by a query of its own (answer_key.rb). The rows
# are written by INSERT ... SELECT over generate_series, never through Ruby
# objects, and each choice is a hash of the row's number and the seed, so
# the same scale and seed give the same database on every machine.
#
#   bundle exec ruby bench/billing/generate.rb --database billing_copy [--scale 1] [--seed 1] [--force]
#
# ROWSHAPE_DATABASE_URL names the Postgres server. The database's comment
# records the scale, the seed, and a digest of this file and the schema,
# so a copy written by other code is written again, and one written by
# this code is left as it is unless --force.
require "digest"
require "optparse"
require_relative "app/billing"
require_relative "answer_key"

module BillingCopy
  DAY = 86_400
  # A choice in [0, 1) for row +i+ and choice +k+: a hash of the two and
  # the seed, so a row's choices do not depend on the order Postgres
  # evaluates rows in.
  RND = <<~SQL
    CREATE OR REPLACE FUNCTION billing_rnd(i bigint, salt bigint) RETURNS double precision
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$ SELECT (hashint8extended(i, salt) & 9007199254740991)::double precision / 9007199254740992.0 $$
  SQL

  COMPANY = %w[Harbor Copper Maple Granite Summit Willow Beacon Cedar Lumen Orbit Prairie Quarry Ridge Sable Tidal Vale].freeze
  TRADE = %w[Works Labs Trading Foods Studio Logistics Clinic Supply Media Partners].freeze
  COMPANY_JA = %w[みなと商店 さくら工房 ひかり食品 あおば設計 しらかば物流].freeze
  GIVEN = %w[Aki Mei Ken Noa Ravi Lena Omar Sofia Tomas Yuki Ines Kofi ハル りん].freeze
  FAMILY = %w[Sato Kim Okafor Silva Novak Haddad Berg Ito Moreau Rossi 山田 鈴木].freeze
  CITIES = ["Lisbon", "Osaka", "Austin", "Leeds", "Lyon", "Turku", "São Paulo", "大阪"].freeze
  ITEMS = ["Pro plan (monthly)", "Team plan (yearly)", "API calls", "Storage GB", "Seats", "Setup fee", "Priority support", "Discount 10%", "サポート費用", "Data export"].freeze

  # The number of rows of each table at +scale+.
  def self.sizes(scale)
    n = ->(count) { [(count * scale).round, 1].max }
    {
      tenants: 40, accounts: n.(100_000), users: n.(150_000), plans: 400, products: n.(2_000), tax_rates: 400,
      subscriptions: n.(120_000), subscription_events: n.(300_000), invoices: n.(1_050_000), cards: n.(80_000),
      bank_transfers: n.(30_000), coupons: [n.(4_000), 40].max, coupon_redemptions: n.(50_000), addresses: n.(100_000),
      usage_records: n.(500_000), api_tokens: n.(2_000), webhook_endpoints: 500, webhook_deliveries: n.(200_000),
      notes: n.(30_000), audit_events: n.(300_000), exports: n.(2_000), dunning_attempts: n.(50_000), legacy_charges: n.(5_000)
    }
  end

  # The comment that says which code wrote the database.
  def self.stamp(scale, seed) = "billing copy scale=#{scale} seed=#{seed} code=#{Digest::SHA256.hexdigest(File.read(__FILE__) + File.read(File.join(__dir__, "app/billing.rb")))[0, 12]}"

  def self.written?(database, scale, seed)
    Billing.establish("postgres")
    comment = ActiveRecord::Base.with_connection do |connection|
      connection.select_value("SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = #{connection.quote(database)}")
    end
    comment == stamp(scale, seed)
  end

  def self.write(database, scale:, seed:)
    Billing.establish("postgres")
    ActiveRecord::Base.with_connection do |connection|
      connection.drop_database(database)
      connection.create_database(database)
    end
    Billing.establish(database)
    Billing.create_schema(copy: true)
    connection = ActiveRecord::Base.lease_connection
    sql = Statements.new(seed, sizes(scale))
    connection.execute(RND)
    emails(connection)
    sql.each do |name, statement|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      connection.execute(statement)
      warn format("%-28s %6.1f s", name, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
    end
    connection.execute("DROP FUNCTION billing_rnd(bigint, bigint)")
    connection.tables.each { connection.reset_pk_sequence!(_1) unless %w[memberships api_tokens].include?(_1) || connection.primary_key(_1).nil? }
    connection.execute("VACUUM ANALYZE")
    connection.execute("COMMENT ON DATABASE #{connection.quote_table_name(database)} IS #{connection.quote(stamp(scale, seed))}")
  end

  # A pool of 500 invented addresses, encrypted as User encrypts its
  # email, for the users to take from by their number: SQL cannot
  # encrypt, and encrypting 150,000 in Ruby is the slow way this script
  # avoids.
  def self.emails(connection)
    connection.execute("CREATE TABLE billing_emails (n integer PRIMARY KEY, ciphertext text NOT NULL)")
    values = (0...500).map { |n| "(#{n}, #{connection.quote(User.type_for_attribute(:email).serialize("user#{n}@example.test"))})" }
    connection.execute("INSERT INTO billing_emails (n, ciphertext) VALUES #{values.join(", ")}")
  end

  # The statements that fill the copy, in order, each with a name.
  class Statements
    include Enumerable

    def initialize(seed, sizes)
      @seed = seed
      @n = sizes
    end

    # A choice in [0, 1) for row +i+, choice +k+.
    def r(k, i = "i") = "billing_rnd(#{i}, #{@seed * 1000 + k})"

    # One of +list+, by choice +k+ of row +i+.
    def pick(list, k, i = "i") = "(ARRAY[#{list.map { quote(_1) }.join(", ")}])[1 + floor(#{r(k, i)} * #{list.size})::int]"

    # A whole number in low..high, by choice +k+ of row +i+.
    def int(low, high, k, i = "i") = "(#{low} + floor(#{r(k, i)} * #{high - low + 1})::int)"

    # A time from +from+ over +years+, by choice +k+ of row +i+.
    def at(k, i = "i", from: "2016-01-01", years: 10) = "(timestamp '#{from}' + make_interval(secs => #{r(k, i)} * #{years * 365 * DAY}))"

    def quote(text) = "'#{text.gsub("'", "''")}'"

    # The tenant of an account, as every table that names an account
    # holds it.
    def tenant_of(account) = "(1 + (#{account} % #{@n[:tenants]}))"

    def each(&)
      statements.each(&)
    end

    def statements
      n = @n
      [
        ["tenants", <<~SQL],
          INSERT INTO tenants (id, name, slug, tier, created_at, updated_at)
          SELECT i, w1 || ' ' || w2, lower(w1) || '-' || lower(w2), CASE WHEN #{r(1)} < 0.2 THEN 'enterprise' ELSE 'standard' END, c, c
          FROM (SELECT i, (ARRAY[#{COMPANY.map { quote(_1) }.join(",")}])[1 + i % #{COMPANY.size}] AS w1,
                          (ARRAY[#{TRADE.map { quote(_1) }.join(",")}])[1 + (i / #{COMPANY.size}) % #{TRADE.size}] AS w2,
                          #{at(2, years: 1)} AS c
                FROM generate_series(1, #{n[:tenants]}) i) s
        SQL
        # One account in 12 is closed, and one closed account in 3 was
        # discarded. The settings name keys of the tenant's own, so their
        # names hold the tenant's slug. Planted: an empty name, and settings
        # an older version kept as a bare JSON string.
        ["accounts", <<~SQL],
          INSERT INTO accounts (id, tenant_id, name, state, currency, settings, created_at, updated_at, deleted_at)
          SELECT i, t.id,
                 CASE WHEN #{r(10)} < 0.001 THEN ''
                      WHEN #{r(11)} < 0.1 THEN #{pick(COMPANY_JA, 12)}
                      ELSE #{pick(COMPANY, 13)} || ' ' || #{pick(TRADE, 14)} END,
                 st, #{pick(%w[USD USD EUR JPY GBP], 15)},
                 CASE WHEN #{r(16)} < 0.002 THEN '"net30"'::jsonb
                      WHEN #{r(17)} < 0.4 THEN NULL
                      ELSE jsonb_build_object('invoice_footer', 'Thank you', t.slug || '.cost_center', 'cc-' || (i % 100)) END,
                 c, c + make_interval(days => #{int(0, 400, 18)}),
                 CASE WHEN st = 'closed' AND #{r(19)} < 0.33 THEN c + make_interval(days => #{int(401, 900, 20)}) END
          FROM (SELECT i, CASE WHEN #{r(21)} < 0.08 THEN 'closed' WHEN #{r(22)} < 0.07 THEN 'suspended' ELSE 'active' END AS st, #{at(23, years: 9)} AS c
                FROM generate_series(1, #{n[:accounts]}) i) a
          JOIN tenants t ON t.id = #{tenant_of("i")}
        SQL
        # The emails are encrypted as the app encrypts them, from a pool of
        # 500 invented addresses (answer_key.rb writes it). Planted: a name
        # an import left padded with a space.
        ["users", <<~SQL],
          INSERT INTO users (id, tenant_id, name, email, role, last_sign_in_at, created_at, updated_at)
          SELECT i, #{tenant_of("i")},
                 #{pick(GIVEN, 30)} || ' ' || #{pick(FAMILY, 31)} || CASE WHEN #{r(32)} < 0.002 THEN ' ' ELSE '' END,
                 (SELECT ciphertext FROM billing_emails WHERE n = i % 500),
                 CASE WHEN #{r(33)} < 0.05 THEN 2 WHEN #{r(34)} < 0.15 THEN 1 ELSE 0 END,
                 CASE WHEN #{r(35)} < 0.7 THEN c + make_interval(days => #{int(1, 300, 36)}) END, c, c
          FROM (SELECT i, #{at(37, years: 9)} AS c FROM generate_series(1, #{n[:users]}) i) u
        SQL
        ["drop the email pool", "DROP TABLE billing_emails"],
        # Each user can open one account, and one user in three a second.
        ["memberships", <<~SQL],
          INSERT INTO memberships (account_id, user_id, tenant_id, access, created_at, updated_at)
          SELECT a, u, #{tenant_of("a")}, #{pick(%w[viewer viewer editor billing], 40, "u * 2 + j")}, c, c
          FROM (SELECT j, u, 1 + ((u * 13 + j * 7919) % #{n[:accounts]}) AS a, #{at(41, "u * 2 + j", years: 9)} AS c
                FROM generate_series(1, #{n[:users]}) u, generate_series(0, 1) j
                WHERE j = 0 OR #{r(42, "u")} < 0.33) m
        SQL
        # Ten plans a tenant, of three classes. Planted: a plan of a class
        # the code no longer has.
        ["plans", <<~SQL],
          INSERT INTO plans (id, tenant_id, type, name, interval, amount_cents, unit_name, features, created_at, updated_at)
          SELECT i, 1 + ((i - 1) % #{n[:tenants]}), ty,
                 #{pick(%w[Starter Team Business Scale Enterprise], 50)} || ' ' || #{int(1, 9, 51)},
                 #{pick(%w[month month year], 52)}, #{int(0, 500, 53)} * 100,
                 CASE WHEN ty = 'MeteredPlan' THEN #{pick(%w[call seat GB], 54)} END,
                 CASE WHEN #{r(55)} < 0.5 THEN '["api","sso"]' WHEN #{r(56)} < 0.5 THEN '[]' END, c, c
          FROM (SELECT i, CASE WHEN i % 97 = 0 THEN 'SeatPlan' WHEN #{r(57)} < 0.5 THEN 'FlatPlan' WHEN #{r(58)} < 0.6 THEN 'MeteredPlan' ELSE 'TieredPlan' END AS ty,
                       #{at(59, years: 2)} AS c
                FROM generate_series(1, #{n[:plans]}) i) p
        SQL
        ["plan_tiers", <<~SQL],
          INSERT INTO plan_tiers (plan_id, up_to, unit_amount_cents)
          SELECT p.id, k * 100, 1000 - k * 100 FROM plans p, generate_series(1, 3) k WHERE p.type = 'TieredPlan'
        SQL
        ["products", <<~SQL],
          INSERT INTO products (id, tenant_id, name, sku, active, created_at, updated_at)
          SELECT i, #{tenant_of("i")}, #{pick(ITEMS, 60)}, 'SKU-' || i, #{r(61)} < 0.9, c, c
          FROM (SELECT i, #{at(62)} AS c FROM generate_series(1, #{n[:products]}) i) p
        SQL
        ["tax_rates", <<~SQL],
          INSERT INTO tax_rates (id, tenant_id, country, region, percentage, created_at, updated_at)
          SELECT i, #{tenant_of("i")}, #{pick(%w[US DE JP GB FR BR], 70)}, CASE WHEN #{r(71)} < 0.3 THEN #{pick(%w[CA NY TX], 72)} END,
                 round((#{r(73)} * 25)::numeric, 2), c, c
          FROM (SELECT i, #{at(74)} AS c FROM generate_series(1, #{n[:tax_rates]}) i) x
        SQL
        # A subscription of a closed account is canceled or expired. Planted:
        # active subscriptions of closed accounts, a quantity of 0 from
        # before the validation, and rows from before periods were kept.
        ["subscriptions", <<~SQL],
          INSERT INTO subscriptions (id, tenant_id, account_id, plan_id, state, quantity, started_at, trial_ends_at,
                                     current_period_start, current_period_end, canceled_at, ended_at, created_at, updated_at)
          SELECT i, tenant_id, account_id, plan_id, st,
                 CASE WHEN #{r(80)} < 0.003 THEN 0 ELSE #{int(1, 50, 81)} END,
                 started, CASE WHEN st = 'trialing' OR #{r(82)} < 0.3 THEN started + interval '14 days' END,
                 CASE WHEN NOT nop THEN period END,
                 CASE WHEN NOT nop THEN period + CASE WHEN yearly THEN interval '1 year' ELSE interval '1 month' END END,
                 CASE WHEN st IN ('canceled', 'expired') THEN started + make_interval(days => #{int(30, 700, 83)}) END,
                 CASE WHEN st = 'expired' THEN started + make_interval(days => #{int(701, 900, 84)}) END,
                 started, started + make_interval(days => #{int(0, 60, 85)})
          FROM (SELECT i, a.tenant_id, a.id AS account_id, a.tenant_id + #{n[:tenants]} * #{int(0, 9, 86)} AS plan_id,
                       CASE WHEN a.state = 'closed' AND #{r(87)} < 0.05 THEN 'active'
                            WHEN a.state = 'closed' THEN CASE WHEN #{r(88)} < 0.5 THEN 'canceled' ELSE 'expired' END
                            WHEN #{r(89)} < 0.05 THEN 'trialing' WHEN #{r(90)} < 0.06 THEN 'past_due' WHEN #{r(91)} < 0.1 THEN 'canceled'
                            ELSE 'active' END AS st,
                       a.created_at + make_interval(days => #{int(0, 30, 92)}) AS started,
                       a.created_at < timestamp '2017-07-01' AND #{r(93)} < 0.5 AS nop,
                       #{r(94)} < 0.25 AS yearly,
                       timestamp '2026-11-01' + make_interval(days => #{int(0, 28, 95)}) AS period
                FROM generate_series(1, #{n[:subscriptions]}) i JOIN accounts a ON a.id = 1 + ((i - 1) % #{n[:accounts]})) s
        SQL
        ["subscription_events", <<~SQL],
          INSERT INTO subscription_events (subscription_id, from_state, to_state, occurred_at)
          SELECT s.id, CASE WHEN e <= #{n[:subscriptions]} THEN NULL ELSE 'trialing' END, CASE WHEN e <= #{n[:subscriptions]} THEN 'trialing' ELSE s.state END,
                 s.started_at + make_interval(days => #{int(0, 30, 100, "e")})
          FROM generate_series(1, #{n[:subscription_events]}) e JOIN subscriptions s ON s.id = 1 + ((e - 1) % #{n[:subscriptions]})
        SQL
        # The k-th invoice of a subscription, a month apart. Planted: no
        # currency from before the NOT NULL the code now asks for, paid
        # before it was issued, and numbers of the form an older version
        # wrote.
        ["invoices", <<~SQL],
          INSERT INTO invoices (id, tenant_id, account_id, subscription_id, number, status, currency, total_cents, memo,
                                issued_at, due_at, paid_at, voided_at, created_at, updated_at)
          SELECT i, tenant_id, account_id, subscription_id,
                 CASE WHEN st = 'draft' THEN NULL
                      WHEN c < timestamp '2017-01-01' AND #{r(110)} < 0.3 THEN 'INV-' || i
                      ELSE tenant_id || '-' || lpad(i::text, 7, '0') END,
                 st,
                 CASE WHEN c < timestamp '2017-06-01' AND #{r(111)} < 0.5 THEN NULL ELSE #{pick(%w[USD USD EUR JPY GBP], 112)} END,
                 #{int(0, 200_000, 113)}, CASE WHEN #{r(114)} < 0.05 THEN 'PO ' || #{int(1000, 9999, 115)} END,
                 CASE WHEN st <> 'draft' THEN c + interval '1 day' END,
                 CASE WHEN st <> 'draft' THEN c + interval '31 days' END,
                 CASE WHEN st = 'paid' THEN c + interval '1 day' + CASE WHEN #{r(116)} < 0.001 THEN interval '-2 days' ELSE make_interval(days => #{int(0, 20, 117)}) END END,
                 CASE WHEN st = 'void' THEN c + make_interval(days => #{int(2, 40, 118)}) END,
                 c, c + interval '1 day' + make_interval(days => #{int(0, 40, 119)})
          FROM (SELECT i, s.tenant_id, s.account_id, s.id AS subscription_id,
                       s.started_at + make_interval(months => ((i - 1) / #{n[:subscriptions]})::int) AS c,
                       CASE WHEN #{r(120)} < 0.03 THEN 'draft' WHEN #{r(121)} < 0.07 THEN 'open' WHEN #{r(122)} < 0.03 THEN 'void'
                            WHEN #{r(123)} < 0.02 THEN 'uncollectible' ELSE 'paid' END AS st
                FROM generate_series(1, #{n[:invoices]}) i JOIN subscriptions s ON s.id = 1 + ((i - 1) % #{n[:subscriptions]})) v
        SQL
        # Twenty slots an invoice, of which it fills 1 to 19, so ids have
        # gaps as a table that lost rows has. Planted: invoices with no
        # items or one, kind 4, which was adjustment, and quantities above
        # today's bound.
        ["line_items", <<~SQL],
          INSERT INTO line_items (id, tenant_id, invoice_id, kind, description, quantity, unit_amount_cents, amount_cents,
                                  period_start, period_end, created_at, updated_at)
          SELECT g, v.tenant_id, v.id, kind,
                 #{pick(ITEMS, 130, "g")} || CASE WHEN #{r(131, "g")} < 0.3 THEN ' × ' || #{int(2, 40, 132, "g")} ELSE '' END,
                 q, u, (CASE WHEN kind = 3 THEN -1 ELSE 1 END) * least(q::bigint * u, 2147483647)::int,
                 v.created_at, v.created_at + interval '1 month', v.created_at, v.created_at
          FROM (SELECT g, 1 + (g - 1) / 20 AS invoice, (g - 1) % 20 AS slot,
                       CASE WHEN #{r(133, "g")} < 0.002 THEN 4 ELSE (ARRAY[0, 0, 0, 1, 1, 1, 1, 2, 2, 3])[1 + floor(#{r(134, "g")} * 10)::int] END AS kind,
                       CASE WHEN #{r(135, "g")} < 0.0003 THEN #{int(100_001, 900_000, 136, "g")} ELSE #{int(1, 1000, 137, "g")} END AS q,
                       #{int(0, 5000, 138, "g")} AS u
                FROM generate_series(1, #{n[:invoices] * 20}) g) l
          JOIN invoices v ON v.id = l.invoice
          WHERE NOT (#{r(139, "v.id")} < 0.005)
            AND (CASE WHEN #{r(140, "v.id")} < 0.05 THEN 0 ELSE #{int(0, 18, 141, "v.id")} END) >= l.slot
        SQL
        ["cards", <<~SQL],
          INSERT INTO cards (id, tenant_id, account_id, brand, exp_month, exp_year, fingerprint, created_at, updated_at)
          SELECT i, #{tenant_of("a")}, a, #{pick(%w[visa visa mastercard amex other], 150)}, #{int(1, 12, 151)}, #{int(2016, 2034, 152)},
                 md5(i::text || 'f'), c, c
          FROM (SELECT i, 1 + (i % #{n[:accounts]}) AS a, #{at(153, years: 9)} AS c FROM generate_series(1, #{n[:cards]}) i) x
        SQL
        ["bank_transfers", <<~SQL],
          INSERT INTO bank_transfers (id, tenant_id, account_id, reference, received_at, created_at, updated_at)
          SELECT i, #{tenant_of("a")}, a, 'BT' || lpad(i::text, 8, '0'), c, c, c
          FROM (SELECT i, 1 + ((i * 3) % #{n[:accounts]}) AS a, #{at(160, years: 9)} AS c FROM generate_series(1, #{n[:bank_transfers]}) i) x
        SQL
        # A payment of each paid invoice and of some open ones that failed.
        # Planted: a source of a type the code no longer has.
        ["payments", <<~SQL],
          INSERT INTO payments (tenant_id, invoice_id, source_type, source_id, status, amount_cents, failure_code, paid_at, created_at, updated_at)
          SELECT v.tenant_id, v.id,
                 CASE WHEN #{r(170, "v.id")} < 0.0005 THEN 'Voucher' WHEN #{r(171, "v.id")} < 0.7 THEN 'Card' ELSE 'BankTransfer' END,
                 CASE WHEN #{r(171, "v.id")} < 0.7 THEN 1 + (v.account_id % #{n[:cards]}) ELSE 1 + (v.account_id % #{n[:bank_transfers]}) END,
                 CASE WHEN v.status = 'paid' THEN 'succeeded' ELSE 'failed' END, greatest(v.total_cents, 1),
                 CASE WHEN v.status <> 'paid' THEN #{pick(%w[card_declined expired_card insufficient_funds], 172, "v.id")} END,
                 v.paid_at, coalesce(v.paid_at, v.issued_at), coalesce(v.paid_at, v.issued_at)
          FROM invoices v WHERE v.status = 'paid' OR (v.status = 'open' AND #{r(173, "v.id")} < 0.2)
        SQL
        ["refunds", <<~SQL],
          INSERT INTO refunds (tenant_id, payment_id, amount_cents, reason, refunded_at)
          SELECT p.tenant_id, p.id, p.amount_cents, #{pick(%w[duplicate fraudulent requested requested], 180, "p.id")}, p.paid_at + interval '3 days'
          FROM payments p WHERE p.status = 'succeeded' AND #{r(181, "p.id")} < 0.022
        SQL
        ["credit_notes", <<~SQL],
          INSERT INTO credit_notes (tenant_id, invoice_id, amount_cents, reason, issued_at)
          SELECT v.tenant_id, v.id, 1 + v.total_cents / 10, CASE WHEN #{r(190, "v.id")} < 0.5 THEN 'goodwill' END, v.issued_at + interval '5 days'
          FROM invoices v WHERE v.status = 'paid' AND #{r(191, "v.id")} < 0.02
        SQL
        # Planted: a percentage above 100 from before the bound.
        ["coupons", <<~SQL],
          INSERT INTO coupons (id, tenant_id, code, percent_off, amount_off_cents, duration, redeem_by, created_at, updated_at)
          SELECT i, #{tenant_of("i")}, 'CODE' || i,
                 CASE WHEN #{r(200)} < 0.01 THEN #{int(101, 200, 201)} WHEN #{r(202)} < 0.6 THEN #{int(5, 50, 203)} END,
                 CASE WHEN #{r(202)} >= 0.6 THEN #{int(1, 100, 204)} * 100 END,
                 #{pick(%w[once once repeating forever], 205)}, CASE WHEN #{r(206)} < 0.5 THEN c + interval '90 days' END, c, c
          FROM (SELECT i, #{at(207)} AS c FROM generate_series(1, #{n[:coupons]}) i) x
        SQL
        ["coupon_redemptions", <<~SQL],
          INSERT INTO coupon_redemptions (tenant_id, coupon_id, account_id, redeemed_at)
          SELECT #{tenant_of("c")}, c, a, #{at(210)}
          FROM (SELECT i, 1 + (i % #{n[:coupons]}) AS c, 1 + ((i * 7) % #{n[:accounts]}) AS a FROM generate_series(1, #{n[:coupon_redemptions]}) i) x
        SQL
        ["addresses", <<~SQL],
          INSERT INTO addresses (tenant_id, account_id, line1, city, postal_code, country, created_at, updated_at)
          SELECT #{tenant_of("i")}, i, #{int(1, 400, 220)} || ' ' || #{pick(%w[Main Mill Station Harbor], 221)} || ' St', #{pick(CITIES, 222)},
                 CASE WHEN #{r(223)} < 0.9 THEN lpad(#{int(0, 99_999, 224)}::text, 5, '0') END, #{pick(%w[US PT JP GB FR FI BR], 225)}, c, c
          FROM (SELECT i, #{at(226, years: 9)} AS c FROM generate_series(1, #{n[:addresses]}) i) x
        SQL
        ["usage_records", <<~SQL],
          INSERT INTO usage_records (tenant_id, subscription_id, metric, quantity, recorded_at)
          SELECT s.tenant_id, s.id, #{pick(%w[api_calls api_calls storage_gb seats], 230, "e")}, #{int(0, 100_000, 231, "e")},
                 s.started_at + make_interval(days => #{int(0, 900, 232, "e")})
          FROM generate_series(1, #{n[:usage_records]}) e JOIN subscriptions s ON s.id = 1 + ((e - 1) % #{n[:subscriptions]})
        SQL
        ["api_tokens", <<~SQL],
          INSERT INTO api_tokens (id, tenant_id, name, token_digest, last_used_at, revoked_at, created_at, updated_at)
          SELECT md5('#{@seed}-' || i)::uuid, #{tenant_of("i")}, #{pick(["deploy", "ci", "reporting", "export job"], 240)}, md5('t' || i),
                 CASE WHEN #{r(241)} < 0.6 THEN c + interval '9 days' END, CASE WHEN #{r(242)} < 0.2 THEN c + interval '30 days' END, c, c
          FROM (SELECT i, #{at(243)} AS c FROM generate_series(1, #{n[:api_tokens]}) i) x
        SQL
        ["webhook_endpoints", <<~SQL],
          INSERT INTO webhook_endpoints (id, tenant_id, url, enabled, created_at, updated_at)
          SELECT i, #{tenant_of("i")}, 'https://hooks.example.test/' || i, #{r(250)} < 0.85, c, c
          FROM (SELECT i, #{at(251)} AS c FROM generate_series(1, #{n[:webhook_endpoints]}) i) x
        SQL
        ["webhook_deliveries", <<~SQL],
          INSERT INTO webhook_deliveries (tenant_id, webhook_endpoint_id, event_type, status_code, attempts, delivered_at)
          SELECT #{tenant_of("w")}, w, #{pick(%w[invoice.paid invoice.voided subscription.canceled], 260)},
                 CASE WHEN #{r(261)} < 0.9 THEN 200 WHEN #{r(262)} < 0.5 THEN 500 END, #{int(1, 4, 263)},
                 CASE WHEN #{r(261)} < 0.9 THEN #{at(264)} END
          FROM (SELECT i, 1 + (i % #{n[:webhook_endpoints]}) AS w FROM generate_series(1, #{n[:webhook_deliveries]}) i) x
        SQL
        ["notes", <<~SQL],
          INSERT INTO notes (tenant_id, notable_type, notable_id, body, created_at, updated_at)
          SELECT #{tenant_of("i")}, CASE WHEN #{r(270)} < 0.5 THEN 'Account' ELSE 'Invoice' END, #{int(1, n[:accounts], 271)},
                 #{pick(["Called about the invoice.", "Asked for a PO number.", "請求書を再送しました。"], 272)}, c, c
          FROM (SELECT i, #{at(273)} AS c FROM generate_series(1, #{n[:notes]}) i) x
        SQL
        ["audit_events", <<~SQL],
          INSERT INTO audit_events (tenant_id, user_id, action, payload, created_at)
          SELECT #{tenant_of("i")}, CASE WHEN #{r(280)} < 0.8 THEN #{int(1, n[:users], 281)} END,
                 #{pick(%w[invoice.finalized subscription.canceled account.updated user.signed_in], 282)},
                 CASE WHEN #{r(283)} < 0.5 THEN jsonb_build_object('source', 'dashboard') WHEN #{r(284)} < 0.5 THEN jsonb_build_object('source', 'api', 'version', 2) END,
                 #{at(285)}
          FROM generate_series(1, #{n[:audit_events]}) i
        SQL
        ["exports", <<~SQL],
          INSERT INTO exports (tenant_id, kind, status, requested_at, finished_at)
          SELECT #{tenant_of("i")}, #{pick(%w[invoices payments usage], 290)}, st, c, CASE WHEN st IN ('done', 'failed') THEN c + interval '2 minutes' END
          FROM (SELECT i, #{pick(%w[done done done failed queued running], 291)} AS st, #{at(292)} AS c FROM generate_series(1, #{n[:exports]}) i) x
        SQL
        ["dunning_attempts", <<~SQL],
          INSERT INTO dunning_attempts (tenant_id, invoice_id, attempt, result, attempted_at)
          SELECT v.tenant_id, v.id, #{int(1, 4, 300, "v.id")}, #{pick(%w[retried failed recovered], 301, "v.id")}, v.due_at + interval '1 day'
          FROM invoices v WHERE v.status IN ('open', 'uncollectible') AND #{r(302, "v.id")} < 0.6
        SQL
        ["legacy_charges", <<~SQL],
          INSERT INTO legacy_charges (tenant_id, account_id, amount_cents, memo, charged_at)
          SELECT #{tenant_of("a")}, a, #{int(100, 99_999, 310)}, CASE WHEN #{r(311)} < 0.5 THEN 'migrated' END,
                 CASE WHEN #{r(312)} < 0.95 THEN #{at(313, from: "2014-01-01", years: 2)} END
          FROM (SELECT i, 1 + (i % #{n[:accounts]}) AS a FROM generate_series(1, #{n[:legacy_charges]}) i) x
        SQL
        # Planted after the children were written: duplicate numbers of one
        # tenant, which no index refused, and invoices deleted by hand with
        # their line items, payments, and the rest left behind.
        ["duplicate invoice numbers", <<~SQL],
          UPDATE invoices v SET number = w.number FROM invoices w
          WHERE w.id = v.id - #{n[:subscriptions]} AND #{r(320, "v.id")} < 0.0005 AND v.number IS NOT NULL AND w.number LIKE '%-%'
        SQL
        ["hard-deleted invoices", "DELETE FROM invoices WHERE #{r(330, "id")} < 0.0005"],
        # The three rare kinds, 1, 2, and 4 line items of ten million, at
        # rows the seed chooses: a period that ends before it starts, a
        # unit price below zero, and a description longer than today's
        # bound.
        ["rare line items", <<~SQL]
          WITH chosen AS (SELECT id, row_number() OVER (ORDER BY #{r(340, "id")}) AS k FROM line_items ORDER BY #{r(340, "id")} LIMIT 7)
          UPDATE line_items l SET
            period_end = CASE WHEN c.k = 1 THEN l.period_start - interval '1 day' ELSE l.period_end END,
            unit_amount_cents = CASE WHEN c.k IN (2, 3) THEN -100 ELSE l.unit_amount_cents END,
            description = CASE WHEN c.k >= 4 THEN rtrim(repeat('Usage adjustment ', 13)) ELSE l.description END
          FROM chosen c WHERE l.id = c.id
        SQL
      ]
    end
  end
end

if $PROGRAM_NAME == __FILE__
  options = {scale: 1.0, seed: 1, database: nil, force: false}
  OptionParser.new do |parser|
    parser.on("--database NAME") { options[:database] = _1 }
    parser.on("--scale F", Float) { options[:scale] = _1 }
    parser.on("--seed N", Integer) { options[:seed] = _1 }
    parser.on("--force") { options[:force] = true }
  end.parse!
  abort "usage: generate.rb --database NAME [--scale F] [--seed N] [--force]" unless options[:database]

  if !options[:force] && BillingCopy.written?(options[:database], options[:scale], options[:seed])
    warn "#{options[:database]} is written already: #{BillingCopy.stamp(options[:scale], options[:seed])}"
  else
    BillingCopy.write(options[:database], scale: options[:scale], seed: options[:seed])
  end
  Billing.establish(options[:database])
  AnswerKey.print(ActiveRecord::Base.lease_connection)
end
