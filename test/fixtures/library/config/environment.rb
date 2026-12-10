# frozen_string_literal: true

# What `rowshape scan` loads in the root of an app. The test that runs the
# command names the database in LIBRARY_DATABASE.
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ENV.fetch("LIBRARY_DATABASE"))
require_relative "../library"
