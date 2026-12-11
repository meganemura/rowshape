# frozen_string_literal: true

# What a Rails app's test/test_helper.rb holds before the recorder's
# lines, for the library app: the test database holds what the seeds
# made, every test runs in a transaction it rolls back, and each parallel
# worker has a database of its own. LIBRARY_DIR is where SQLite keeps the
# databases, and LIBRARY_WORKERS the number of workers.
require "active_record"
require "active_record/fixtures"
require "active_support/test_case"
require "minitest/autorun"
require_relative "../library"

Library.connect(Library.database("suite", dir: ENV["LIBRARY_DIR"]))
Library.today!

class ActiveSupport::TestCase
  include ActiveRecord::TestFixtures
  self.use_transactional_tests = true
  workers = ENV.fetch("LIBRARY_WORKERS", "1").to_i
  if workers > 1
    parallelize(workers:, threshold: 0, parallelize_databases: false)
    parallelize_setup do |worker|
      Library.connect(Library.database("suite#{worker}", dir: ENV["LIBRARY_DIR"]))
      Library.today!
    end
  end
end
