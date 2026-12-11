# frozen_string_literal: true

# What `rowshape scan` loads in the root of the library app one month on
# (../../next.rb), on the database LIBRARY_DATABASE names.
require "active_record"
require_relative "../../catalog"
require_relative "../../next"
ActiveRecord::Base.establish_connection(Library.config(ENV.fetch("LIBRARY_DATABASE")))
