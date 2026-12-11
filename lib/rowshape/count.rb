# rbs_inline: enabled
# frozen_string_literal: true

module Rowshape
  # How many children a row has through one association: the feature that
  # reads other rows. Both directions live here, as a column kind's do in
  # Kinds, so the smallest count and a drawn one come from the same code.
  # A count is not a value of the row, so a built row leaves it out, and a
  # test makes that many children.
  module Count
    SUFFIX = " count" #: String
    # The same bands as a JSON container's size: code most often branches
    # on none, one, and many.
    MANY = "2+" #: String
    CLASSES = ["0", "1", MANY].freeze #: Array[String]
    # How far past 2 a drawn count of 2+ runs. A test makes each child it
    # is told to, so a wide band would make every case slow.
    SPAN = 3 #: Integer

    # @rbs association: String
    # @rbs return: String
    def self.name(association) = "#{association}#{SUFFIX}"

    # @rbs count: Integer
    # @rbs return: String
    def self.classify(count) = count < 2 ? count.to_s : MANY

    # @rbs association: String
    # @rbs klass: String
    # @rbs choose: Kinds::_Choices
    # @rbs return: Integer
    def self.build(association, klass, choose)
      case klass
      when CLASSES.fetch(0) then 0
      when CLASSES.fetch(1) then 1
      when MANY then choose.integer(2, 2 + SPAN)
      else raise Error, "#{name(association)} has no class #{klass}"
      end
    end
  end
end
