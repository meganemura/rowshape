# frozen_string_literal: true

# What `rowshape scan` loads in the root of an app. The test that runs the
# command names the database in LIBRARY_DATABASE: a file on SQLite, or a
# database's name on the server ROWSHAPE_DATABASE names.
require "active_record"
require_relative "../library"
ActiveRecord::Base.establish_connection(Library.config(ENV.fetch("LIBRARY_DATABASE")))
