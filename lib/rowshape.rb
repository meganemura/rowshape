# rbs_inline: enabled
# frozen_string_literal: true

require "json"
require "time"
require_relative "rowshape/version"
require_relative "rowshape/column"
require_relative "rowshape/kinds"
require_relative "rowshape/shape"
require_relative "rowshape/census"
require_relative "rowshape/shape_file"

# Reads the rows of a production copy into shapes, features that hold no
# value, and gives a test suite the few shapes that cover every pair of
# features: as the smallest row of each, as a hegeltest generator, and as
# the shapes production has that the tests do not make.
module Rowshape
  class Error < StandardError; end

  # @rbs path: String
  # @rbs return: ShapeFile
  def self.load(path) = ShapeFile.load(path)

  # A row as one line of JSON. A time is written in ISO 8601, which a
  # database and Time.iso8601 both read back. JSON cannot hold a string
  # that is not UTF-8, so such a string is written as Ruby writes its bytes.
  # @rbs row: Hash[String, untyped]
  # @rbs return: String
  def self.json(row)
    JSON.generate(row.transform_values do |value|
      case value
      when ::Time then value.utc.iso8601
      when String then value.valid_encoding? ? value : value.inspect[1...-1]
      else value
      end
    end)
  end
end
