# frozen_string_literal: true

require_relative "lib/rowshape/version"

Gem::Specification.new do |spec|
  spec.name = "rowshape"
  spec.version = Rowshape::VERSION
  spec.authors = ["meganemura"]
  spec.summary = "Read a production copy into a file of row shapes that holds no value, and give tests the smallest row of each shape."
  spec.homepage = "https://github.com/meganemura/rowshape"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.3.0"
  # The skill ships with the gem, so an app can link the copy that matches
  # the version it bundles.
  spec.files = Dir["lib/**/*.rb", "sig/**/*.rbs", "sig-hegel/**/*.rbs", "sig-hegel-legacy/*.rbs", "exe/*", "skills/**/*", "README.md", "README.ja.md", "LICENSE", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["rowshape"]
  # No runtime dependency. The scan runs inside the host app and uses its
  # ActiveRecord; rowshape/hegel uses the host's hegeltest.
end
