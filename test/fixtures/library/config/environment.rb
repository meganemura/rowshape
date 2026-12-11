# frozen_string_literal: true

# What `rowshape scan` loads in the root of an app. The test that runs the
# command names the database in LIBRARY_DATABASE: a file on SQLite, or a
# database's name on the server ROWSHAPE_DATABASE names. LIBRARY_SCHEMA,
# when set, names the test environment's database, whose schema
# `rowshape verdicts` reads.
require "active_record"
require_relative "../catalog"
ActiveRecord::Base.establish_connection(Library.config(ENV.fetch("LIBRARY_DATABASE")))
ActiveRecord::Base.configurations = {"test" => Library.config(ENV["LIBRARY_SCHEMA"])} if ENV["LIBRARY_SCHEMA"]
