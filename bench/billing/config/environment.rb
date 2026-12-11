# frozen_string_literal: true

# What rowshape scan, verdicts, and results load in the root of the billing
# stand-in: today's code, on the database BILLING_DATABASE names on the
# Postgres server ROWSHAPE_DATABASE_URL names. BILLING_SCHEMA, when set,
# names the test environment's database, whose schema rowshape verdicts
# reads.
require_relative "../app/billing"
Billing.establish(ENV.fetch("BILLING_DATABASE"))
ActiveRecord::Base.configurations = {"test" => Billing.config(ENV["BILLING_SCHEMA"])} if ENV["BILLING_SCHEMA"]
