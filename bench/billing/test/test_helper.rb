# frozen_string_literal: true

# The billing stand-in's test helper, with the lines rowshape's skill gives
# for the recorder after the app's own. It runs in the folder that holds
# tmp/prod.json, the file of production, and writes tmp/test.json there.
require_relative "app_helper"

require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

class ActiveSupport::TestCase
  teardown { ROWSHAPE.record }
  parallelize_teardown { |_| ROWSHAPE.write }
end
Minitest.after_run { ROWSHAPE.write }
