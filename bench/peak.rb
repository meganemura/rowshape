# frozen_string_literal: true

# Loaded with -r into the command the benchmark times. At exit it writes
# the process's peak resident memory, in kB, to the file
# ROWSHAPE_BENCH_PEAK names. It reads /proc, so it writes nothing outside
# Linux. Registered before the command's own at_exit hooks, so it runs
# after them, when the work is done.
at_exit do
  path = ENV["ROWSHAPE_BENCH_PEAK"]
  status = "/proc/self/status"
  File.write(path, File.read(status)[/^VmHWM:\s+(\d+)/, 1].to_s) if path && File.exist?(status)
end
