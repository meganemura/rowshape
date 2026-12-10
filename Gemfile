# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "minitest", "6.0.6"
# The tests read rows through ActiveRecord from SQLite, the way a host app
# hands them to the scan.
gem "activerecord", "8.1.4.1"
gem "sqlite3", "2.10.2"
# Only rowshape/hegel requires it. The property tests draw with it too.
gem "hegeltest", "0.1.1"

# ROWSHAPE_DATABASE=postgres or mysql runs the tests on that database. A
# contributor without the client libraries leaves the group out
# (BUNDLE_WITHOUT=databases), and the SQLite run needs neither.
group :databases do
  gem "pg", "1.7.0"
  gem "mysql2", "0.5.7"
end

# CI checks lib/ with Steep against the signatures rbs-inline writes.
group :types do
  gem "steep", "2.1.0", require: false
  gem "rbs-inline", "0.14.0", require: false
end
