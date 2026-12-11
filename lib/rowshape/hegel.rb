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
      #
      # The integer is drawn whatever the boolean says, so the number of
      # draws never depends on a drawn value. When a shrink turned the
      # boolean off, the draws after it moved one place, and most of the
      # engine's attempts then read past the end of the choices it had
      # kept.
      # @rbs low: Integer
      # @rbs high: Integer
      # @rbs return: Integer
      def integer(low, high)
        return low if low == high

        take = @source.draw_boolean(0.5)
        value = @source.draw_integer(low, high)
        take ? value : Kinds::Least.integer(low, high)
      end

      #: [T] (Array[T] list) -> T
      def pick(list) = list.fetch(@source.draw_integer(0, list.size - 1))
    end

    # A drawn row, how many children to make through each association its
    # table counts, and the parent to plant first through each belongs_to
    # it reads. It stays a Hash, so Model.instantiate and insert! take it
    # as it is, and its inspect shows the counts and the parents, so a
    # failure report names them too.
    class Row < ::Hash #[String, untyped]
      attr_reader :children #: Hash[String, Integer]
      attr_reader :parents #: Hash[String, Parent::found]

      # @rbs row: Hash[String, untyped]
      # @rbs children: Hash[String, Integer]
      # @rbs parents: Hash[String, Parent::found]
      # @rbs return: void
      def initialize(row, children, parents = {})
        super()
        merge!(row)
        @children = children
        @parents = parents
      end

      # @rbs return: String
      def inspect = "#{super}#{" children=#{children.inspect}" unless children.empty?}#{" parents=#{parents.inspect}" unless parents.empty?}"
    end

    # A generator of rows of +census+'s table, each of one of +shapes+, as
    # a Row whose children and parents are drawn within their classes. The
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
        shape = positions.fetch(source.draw_integer(0, positions.size - 1))
        draws = Draws.new(source)
        Row.new(census.row(shape, draws), census.children(shape).to_h { |name, klass| [name, Count.build(name, klass, draws)] }, census.parents(shape, draws))
      end
    end

    # A generator of values of +column+ in class +klass+.
    # @rbs column: Column
    # @rbs klass: String
    # @rbs return: ::Hegel::Generator
    def self.value(column, klass) = ::Hegel::Generators.composite { Kinds.build(column, klass, Draws.new(_1)) }
  end
end
