# rbs_inline: enabled
# frozen_string_literal: true

require_relative "rowshape/version"
require_relative "rowshape/column"
require_relative "rowshape/kinds"

# Reads the rows of a production copy into shapes, features that hold no
# value, and gives a test suite the few shapes that cover every pair of
# features: as the smallest row of each, as a hegeltest generator, and as
# the shapes production has that the tests do not make.
module Rowshape
  class Error < StandardError; end
end
