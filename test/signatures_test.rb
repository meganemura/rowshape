# frozen_string_literal: true

# RBS loads every file under sig/ when a host requests rowshape. Only the
# optional adapter should ask the host to supply hegeltest's types.
require "test_helper"

class SignaturesTest < Minitest::Test
  def test_the_gem_ships_the_adapter_separately_for_both_generator_signatures
    spec = Gem::Specification.load(File.expand_path("../rowshape.gemspec", __dir__))
    assert_includes spec.files, "sig/generated/rowshape.rbs"
    assert_includes spec.files, "sig-hegel/generated/hegel.rbs"
    assert_includes spec.files, "sig-hegel/generator.rbs"
    assert_includes spec.files, "sig-hegel-legacy/generator.rbs"
    refute_includes spec.files, "sig/generated/rowshape/hegel.rbs"
  end
end
