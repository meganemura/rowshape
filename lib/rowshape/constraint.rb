# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # A rule a stored row can break that the rule feature does not run: a
  # uniqueness validator the code declares, or a NOT NULL, a unique index,
  # a check, or a foreign key that one version's schema declares and the
  # copy lacks. broken is how many rows of the part read break it, or nil
  # where SQL cannot count them, and reason then says why.
  #
  # name is made of names the code declares and words of rowshape's own,
  # never of a value: a check is named by its name, not its expression,
  # which can hold literals. NAMES holds each form, and the grammar of the
  # file refuses any other. It is pure: the source builds the names, and
  # the file reads and writes them.
  Constraint = Data.define(
    :name, #: String
    :broken, #: Integer?
    :reason #: String?
  )

  class Constraint
    # A name a constraint holds: a table's, a column's, a check's, or an
    # index's. A space or a comma would make a name ambiguous, so a name
    # that holds one is refused where it is built.
    PART = "[^ ,]+" #: String

    # Why a constraint is not counted: an option of a uniqueness validator
    # that plain SQL cannot follow, an attribute type that changes a value
    # before the validator's query compares it (type), an attribute or a
    # scope named by its association, whose value Rails reads through the
    # parent row (association), a column or a table the copy lacks, a
    # unique index on an expression or a prefix of its columns, or the
    # exception its query raised, as "raised Class".
    REASONS = ["if", "unless", "conditions", "allow_blank", "type", "association", "no column", "no table", "expression", "lengths"].freeze #: Array[String]
    RAISED = "raised " #: String

    # The forms of a constraint's name, as a table's names fill them. A
    # name two constraints of a table would share, such as two uniqueness
    # validators of one column with other conditions, ends with the
    # number of each after the first, in the order the code declares them:
    # " 2", " 3".
    # @rbs table: String
    # @rbs return: Array[Regexp]
    def self.forms(table)
      prefix = Regexp.escape(table)
      list = "#{PART}(?:,#{PART})*"
      nth = "(?: (?<nth>[2-9]|[1-9][0-9]+))?"
      [
        /\A#{prefix} uniqueness (?<columns>#{PART})(?: scope (?<scope>#{list}))?(?: of (?<model>#{Grammar::CLASS}))?#{nth}\z/,
        /\A#{prefix}\.(?<columns>#{PART}) not null#{nth}\z/,
        /\A#{prefix} unique index (?<index>#{PART})#{nth}\z/,
        /\A#{prefix} unique (?<columns>#{list})#{nth}\z/,
        /\A#{prefix} check (?<check>#{PART})#{nth}\z/,
        /\A#{prefix} foreign key (?<columns>#{list})#{nth}\z/
      ]
    end

    # +names+ with each name after its first ended with its number, as
    # forms reads it.
    # @rbs names: Array[String]
    # @rbs return: Array[String]
    def self.numbered(names)
      seen = Hash.new(0) #: Hash[String, Integer]
      names.map { |name| (seen[name] += 1) == 1 ? name : "#{name} #{seen[name]}" }
    end

    # The parts of +name+, a constraint of +table+, by what each names:
    # "columns" and "scope" the columns it reads, "model" the class of a
    # uniqueness validator a subclass declares, "index" and "check" their
    # own names, and "nth" its number. nil when +name+ has no form of a
    # constraint.
    # @rbs table: String
    # @rbs name: String
    # @rbs return: Hash[String, Array[String]]?
    def self.parts(table, name)
      match = forms(table).lazy.filter_map { _1.match(name) }.first or return
      match.named_captures.compact.transform_values { _1.split(",") }
    end

    # Whether +reason+ is one a constraint can give.
    # @rbs reason: String
    # @rbs return: bool
    def self.reason?(reason)
      REASONS.include?(reason) || (reason.start_with?(RAISED) && reason.delete_prefix(RAISED).match?(Grammar::CONSTANT))
    end

    # @rbs return: bool
    def counted? = !broken.nil?

    # The rows two parts of one table break it, as Census#+ adds them: a
    # count, unless either part could not count it.
    # @rbs other: Constraint
    # @rbs return: Constraint
    def +(other)
      mine, yours = broken, other.broken
      return with(broken: nil, reason: reason || other.reason) if mine.nil? || yours.nil?

      with(broken: mine + yours)
    end

    # A constraint before it is counted: its name, and the query that
    # counts the rows that break it, or the reason it is not counted. The
    # source plans it before any row is read, so an argument it refuses
    # stops a scan at once, and the scan counts it after the table's rows.
    Pending = Data.define(
      :name, #: String
      :reason, #: String?
      :count #: (^() -> Integer)?
    )

    class Pending
      # The constraint with its count. A query the copy refuses, such as a
      # check that reads a column the copy lacks, gives the class of its
      # error as the reason, and the scan goes on.
      # @rbs return: Constraint
      def call
        query = count
        return Constraint.new(name:, broken: nil, reason:) unless query

        Constraint.new(name:, broken: query.call, reason: nil)
      rescue StandardError => e
        Constraint.new(name:, broken: nil, reason: "#{RAISED}#{Grammar.named(e.class)}")
      end
    end
  end
end
