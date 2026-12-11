# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # One belongs_to of a table, as the file names it, and what a row's
  # parent through it is: the feature that reads a row of another table.
  # Both directions live here, as a column kind's do in Kinds: classify
  # reads the parent the source found into the classes of its features,
  # and build makes the parent a row of a shape needs, with each choice at
  # its least or drawn. A parent is not a value of the row, so a built row
  # leaves it out, and a test plants the parent first. A parent is read
  # as the scan reads a table, with no scope, and as the app reads it
  # through the association, so a row the app's read leaves out is
  # hidden, and missing is a key that names no row at all.
  #
  # columns are the parent's state columns, as the parent's own table
  # declares them: the ones whose values the code lists, its booleans, and
  # the ones a person named. A polymorphic belongs_to, which foreign_type
  # marks, has none: its parents are rows of more than one table.
  Parent = Data.define(
    :name, #: String
    :foreign_key, #: String
    :foreign_type, #: String?
    :columns #: Array[Column]
  )

  class Parent
    # @rbs!
    #   # The parent's row as the driver handed it over, the row of a
    #   # parent the app's read does not find, or the class that says why
    #   # the row has none.
    #   type found = Hash[String, untyped] | Hidden | String

    # A parent whose row is there and that the app's read through the
    # association does not find: the parent model's default scope, or the
    # association's own scope, leaves it out. state is the row as the
    # driver handed it over, or, built, the value of each state column.
    # The scope's condition is the code's, so state holds none of it.
    Hidden = Data.define(
      :state #: Hash[String, untyped]
    )

    # The foreign key is NULL. Each state column of a row with no parent
    # has this class too.
    NONE = "n/a" #: String
    PRESENT = "present" #: String
    # The key names a row, and the read through the association, under the
    # parent's default scope and the association's own scope, finds none:
    # the code reads no parent where the copy holds one.
    HIDDEN = "hidden" #: String
    # The key names no row at all.
    MISSING = "missing" #: String
    # A polymorphic type that names no model of the app. The type's text
    # is the row's, so the class never holds it.
    UNKNOWN = "unknown type" #: String
    SUFFIX = " parent" #: String
    CLASSES = [NONE, PRESENT, HIDDEN, MISSING, UNKNOWN].freeze #: Array[String]

    # @rbs return: String
    def feature = "#{name}#{SUFFIX}"

    # @rbs column: Column
    # @rbs return: String
    def state(column) = "#{name}.#{column.name}"

    # @rbs return: Array[String]
    def names = [feature, *columns.map { state(_1) }]

    # The parent as a shape file and a scan's place hold it, its state
    # columns as plain Hashes.
    # @rbs return: Hash[Symbol, untyped]
    def declared = {**to_h, columns: columns.map(&:to_h)}

    # Whether +klass+ is a class classify can give the feature +name+ of
    # this parent: its own, or a state column's, which is n/a where the
    # row has no parent.
    # @rbs name: String
    # @rbs klass: String
    # @rbs return: bool
    def admits?(name, klass)
      return CLASSES.include?(klass) if name == feature

      column = columns.find { state(_1) == name }
      !column.nil? && (klass == NONE || Kinds.admits?(column, klass))
    end

    # The row's columns that find the parent, which every feature of the
    # parent reads.
    # @rbs return: Array[String]
    def reads = [foreign_key, foreign_type].compact

    # A state column is classified as the parent's own scan classifies it,
    # a hidden parent's too: its row is there.
    # @rbs found: found
    # @rbs return: Array[String]
    def classify(found)
      case found
      when String then [found, *columns.map { NONE }]
      when Hidden then [HIDDEN, *columns.map { Kinds.classify(_1, found.state[_1.name]) }]
      else [PRESENT, *columns.map { Kinds.classify(_1, found[_1.name]) }]
      end
    end

    # The parent a row of these classes needs: the value of each state
    # column, built inside its class, as a Hidden for a hidden parent, or
    # the class that says why the row has none. A test plants a hidden
    # parent as it plants a present one, then sets what the scope reads,
    # such as a deleted_at: the scope's condition is the code's, and no
    # class holds it. A file edited by hand can hold a parent that is
    # present with a column that is n/a, or the other way; no row has one.
    # @rbs classes: Hash[String, String]
    # @rbs choose: Kinds::_Choices
    # @rbs return: found
    def build(classes, choose)
      klass = classes.fetch(feature)
      raise Error, "#{feature} has no class #{klass}" unless CLASSES.include?(klass)

      present = [PRESENT, HIDDEN].include?(klass)
      wrong = columns.find { (classes.fetch(state(_1)) == NONE) == present }
      raise Unsatisfiable, "no row has #{feature} #{klass} and #{state(wrong)} #{classes.fetch(state(wrong))}" if wrong
      return klass unless present

      built = columns.to_h { [_1.name, Kinds.build(_1, classes.fetch(state(_1)), choose)] }
      klass == HIDDEN ? Hidden.new(state: built) : built
    end
  end
end
