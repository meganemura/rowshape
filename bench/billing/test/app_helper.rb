# frozen_string_literal: true

# What the billing stand-in's test/test_helper.rb holds before the
# recorder's lines: the test database, BILLING_TEST_DATABASE on the server
# ROWSHAPE_DATABASE_URL names, holds today's schema and the seeds, every
# test runs in a transaction it rolls back, and the factories build rows
# through the models, as an app's own helpers do.
require "active_record"
require "active_record/fixtures"
require "active_support/test_case"
require "minitest/autorun"
require_relative "../app/billing"
require_relative "factories"

Billing.connect(ENV.fetch("BILLING_TEST_DATABASE", "billing_test"))
Billing.create_schema
Factories.seed!

class ActiveSupport::TestCase
  include ActiveRecord::TestFixtures
  include Factories
  self.use_transactional_tests = true
end
