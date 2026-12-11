# frozen_string_literal: true

# What `rowshape verdicts` loads in the root of the library app with
# stricter rules (../../stricter.rb), on the database LIBRARY_DATABASE
# names, with its schema's database, the test environment's, in
# LIBRARY_SCHEMA.
require "active_record"
require_relative "../../catalog"
require_relative "../../stricter"
ActiveRecord::Base.establish_connection(Library.config(ENV.fetch("LIBRARY_DATABASE")))
ActiveRecord::Base.configurations = {"test" => Library.config(ENV["LIBRARY_SCHEMA"])} if ENV["LIBRARY_SCHEMA"]
