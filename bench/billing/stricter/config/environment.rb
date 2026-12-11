# frozen_string_literal: true

# What rowshape verdicts loads in the root of the billing stand-in with
# stricter rules (../../app/stricter.rb), on the database BILLING_DATABASE
# names, with its schema's database, the test environment's, in
# BILLING_SCHEMA.
require_relative "../../app/billing"
require_relative "../../app/stricter"
Billing.establish(ENV.fetch("BILLING_DATABASE"))
ActiveRecord::Base.configurations = {"test" => Billing.config(ENV["BILLING_SCHEMA"])} if ENV["BILLING_SCHEMA"]
