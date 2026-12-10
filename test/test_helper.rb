# frozen_string_literal: true

require "minitest/autorun"
require "hegel"
require "rowshape"

module Minitest
  class Test
    include Hegel::Syntax::Methods

    # Every column attribute named, so a test spells only what it means.
    def column(name, kind, min: nil, max: nil, max_length: nil, listed: nil, keys: false)
      Rowshape::Column.new(name:, kind:, min:, max:, max_length:, listed:, keys:)
    end

    def feature(column, klass) = Rowshape::Feature.new(column:, klass:)

    def shape(*features) = Rowshape::Shape.new(features: features.map { feature(*_1) })
  end
end

# Columns of every kind with drawn bounds, lengths, and lists, and stored
# values of each kind, including the ones only an older import leaves.
module Draw
  extend Hegel::Syntax::Methods

  KINDS = %i[reference time boolean integer string json other listed listed_integer].freeze

  # Characters of every kind the string classes tell apart, and the two
  # Ruby's strip treats unlike the others: a null strips, an ideographic
  # space does not.
  PIECES = [" ", "\t", "\n", "\0", "　", "a", "Z", "~", "0", "9", "あ", "ン", "ー", "漢", "é", "😀"].freeze

  def self.column(tc, name = "c")
    kind = tc.draw(sampled_from(KINDS))
    case kind
    when :integer
      min = tc.draw(optional(integers(min_value: -2**40, max_value: 2**40)))
      max = tc.draw(optional(integers(min_value: min || -2**40, max_value: 2**40)))
      Rowshape::Column.new(name:, kind: :integer, min:, max:, max_length: nil, listed: nil, keys: false)
    when :string
      max_length = tc.draw(optional(integers(min_value: 0, max_value: 50)))
      Rowshape::Column.new(name:, kind: :string, min: nil, max: nil, max_length:, listed: nil, keys: false)
    when :listed
      listed = tc.draw(arrays(text(max_size: 4), min_size: 1, max_size: 5))
      Rowshape::Column.new(name:, kind: :string, min: nil, max: nil, max_length: nil, listed:, keys: false)
    when :listed_integer
      # An integer enum's values, which start at 0 most often.
      listed = tc.draw(arrays(integers(min_value: -2, max_value: 4), min_size: 1, max_size: 5)).map(&:to_s)
      Rowshape::Column.new(name:, kind: :integer, min: nil, max: nil, max_length: nil, listed:, keys: false)
    when :json
      Rowshape::Column.new(name:, kind: :json, min: nil, max: nil, max_length: nil, listed: nil, keys: tc.draw(booleans))
    else
      Rowshape::Column.new(name:, kind:, min: nil, max: nil, max_length: nil, listed: nil, keys: false)
    end
  end

  def self.raw(tc, column)
    return nil if tc.draw(booleans(p: 0.1))

    case column
    in { listed: Array => listed, kind: :integer }
      tc.draw(one_of(sampled_from(listed.map(&:to_i)), integers(min_value: -2**40, max_value: 2**40), sampled_from(listed + ["x", "1.5"])))
    in { listed: Array => listed } then tc.draw(one_of(sampled_from(listed), text(max_size: 6)))
    in { kind: :integer }
      tc.draw(one_of(integers(min_value: -2**40, max_value: 2**40), sampled_from([0, 1, 2, -1, column.min, column.max].compact), sampled_from(["x", "12", " 3", "1.5"])))
    in { kind: :string } then string(tc)
    in { kind: :boolean } then tc.draw(sampled_from([true, false, 1, 0, "t", "f", "1", "0"]))
    in { kind: :time } then time(tc)
    in { kind: :json } then json(tc)
    else tc.draw(one_of(integers, text(max_size: 5)))
    end
  end

  # A few instants half a day apart, so two draws often meet, in each form
  # a driver hands one over, and stored values that read as no time.
  def self.time(tc)
    at = Time.utc(2026, 1, 1) + tc.draw(integers(min_value: 0, max_value: 3)) * 43_200
    case tc.draw(integers(min_value: 0, max_value: 4))
    when 0 then at
    when 1 then at.strftime("%Y-%m-%d %H:%M:%S.%6N")
    when 2 then at.getlocal("+09:00").iso8601
    when 3 then at.to_date
    else tc.draw(sampled_from(["x", "", "0000-00-00 00:00:00", "2026-13-40", 7]))
    end
  end

# A JSON document as the text a driver hands over, or as the value
# JSON.parse gives (a bare string only as text, which is what a Ruby
# string in a row means), or stored text that is no JSON.
def self.json(tc)
  return tc.draw(sampled_from(["x", "", "{", "nul", "\xFF"])) if tc.draw(booleans(p: 0.1))

  scalar = one_of(just(nil), booleans, integers, floats, text(max_size: 3))
  value = tc.draw(one_of(scalar, arrays(scalar, max_size: 4), hashes(text(max_size: 3), scalar, max_size: 14)))
  value.is_a?(String) || tc.draw(booleans) ? JSON.generate(value) : value
end

  def self.string(tc)
    return tc.draw(binary(max_size: 4)) if tc.draw(booleans(p: 0.1))

    tc.draw(arrays(one_of(sampled_from(PIECES), characters), max_size: 60)).join
  end
end

# The choices of Kinds.build, passed on to +choose+, each call kept with
# its bounds, so a test can tell which choices a value made.
class Calls
  attr_reader :calls

  def initialize(choose)
    @choose = choose
    @calls = []
  end

  def integer(low, high)
    @calls << [:integer, low, high]
    @choose.integer(low, high)
  end

  def pick(list)
    @calls << [:pick, list]
    @choose.pick(list)
  end

  # The calls alone, so a failure report does not print the test case.
  def inspect = "#<Calls #{calls.inspect}>"
end
