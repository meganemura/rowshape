# rbs_inline: enabled
# frozen_string_literal: true

# The hegeltest adapter, and the one file that loads hegeltest, so the scan
# and the rest of rowshape run in an app that does not bundle it.
require "hegel"
require_relative "../rowshape"

module Rowshape
  # Rows of a census's shapes as hegeltest generators. A row is drawn
  # inside its shape: every value is drawn within its class, so the test
  # sees more than the smallest row, and Hegel shrinks each value back
  # toward it.
  module Hegel
    # The choices of Kinds.build, drawn from a test case. Each draw shrinks
    # toward the choice Kinds::Least makes: an integer toward zero, a pick
    # toward the first of its list.
    class Draws
      # @rbs @source: ::Hegel::Generators::CompositeGenerator::BlockTestCase

      # @rbs source: ::Hegel::Generators::CompositeGenerator::BlockTestCase
      # @rbs return: void
      def initialize(source)
        @source = source
      end

      # Half the draws take the least choice. An old row's value tends to
      # sit at the edge of its band (0 under a minimum of 1), and the engine
      # rarely draws the edge of a wide band: in 200 test cases that drew a
      # count below its minimum of 1, none drew 0. The boolean shrinks
      # toward false, which is the least choice, so a failure still shrinks
      # to the smallest row.
      # @rbs low: Integer
      # @rbs high: Integer
      # @rbs return: Integer
      def integer(low, high)
        return low if low == high
        return Kinds::Least.integer(low, high) unless @source.draw_boolean(0.5)

        @source.draw_integer(low, high)
      end

      #: [T] (Array[T] list) -> T
      def pick(list) = list.fetch(@source.draw_integer(0, list.size - 1))
    end

    # A generator of rows of +census+'s table, each of one of +shapes+. The
    # shapes go simplest first: the ones today's rules let in, then the
    # ones more rows have. Hegel shrinks the choice of shape toward the
    # front, so a failure is reported on the simplest shape that still
    # fails.
    #
    # The shapes today's rules refuse take half the positions, however few
    # they are, because a suite's own data cannot make them: each is listed
    # again after the others. With one position each, a table of 20 shapes,
    # 4 of them refused, left 2 runs in 116 of a 200-case property without
    # the row that fails it; with half the positions, and the edge of each
    # band drawn half the time, 100 runs in 100 found it. They stay one
    # list, so a lower position is always a simpler shape and the shrink
    # needs to lower only the position.
    # @rbs census: Census
    # @rbs shapes: Array[Shape]
    # @rbs return: ::Hegel::Generator
    def self.rows(census, shapes: census.cover)
      raise Error, "#{census.table.name} has no shapes to draw from" if shapes.empty?

      ok, refused = shapes.sort_by { |shape| [-census.counts.fetch(shape, 0), shape.key] }.partition(&:ok?)
      positions = ok + refused * (refused.empty? ? 0 : [1, ok.size.fdiv(refused.size).ceil].max)
      ::Hegel::Generators.composite do |source|
        census.row(positions.fetch(source.draw_integer(0, positions.size - 1)), Draws.new(source))
      end
    end

    # A generator of values of +column+ in class +klass+.
    # @rbs column: Column
    # @rbs klass: String
    # @rbs return: ::Hegel::Generator
    def self.value(column, klass) = ::Hegel::Generators.composite { Kinds.build(column, klass, Draws.new(_1)) }
  end
end
