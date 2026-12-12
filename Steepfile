# frozen_string_literal: true

# `sig` holds this gem's own signatures, which the gem ships. `sig-deps`
# holds stubs for the parts of ActiveRecord that the one boundary file
# calls; it is not shipped. hegeltest ships RBS of its own.
target :lib do
  signature "sig", "sig-deps", "sig-hegel/generated", "sig-hegel-legacy"
  check "lib"
  library "json", "time", "date", "digest", "fileutils", "hegeltest"

  # Steep reports a node it cannot type as UnexpectedError and skips the
  # rest of that node. The default level is hint, so the check would pass.
  configure_code_diagnostics do |hash|
    hash[Steep::Diagnostic::Ruby::UnexpectedError] = :error
  end
end
