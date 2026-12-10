# frozen_string_literal: true

# Loaded with -r into the command the benchmark times. At exit it writes
# the process's peak resident memory and its anonymous resident memory, in
# kB, to the file ROWSHAPE_BENCH_PEAK names. The peak counts the pages of
# the database file SQLite maps into memory (ActiveRecord asks it for up to
# 128 MB), which grow with the rows read and which the kernel can drop; the
# anonymous memory is the process's own. It reads /proc, so it writes
# nothing outside Linux. Registered before the command's own at_exit hooks,
# so it runs after them, when the work is done.
at_exit do
  path = ENV["ROWSHAPE_BENCH_PEAK"]
  status = "/proc/self/status"
  if path && File.exist?(status)
    text = File.read(status)
    File.write(path, "#{text[/^VmHWM:\s+(\d+)/, 1]} #{text[/^RssAnon:\s+(\d+)/, 1]}")
  end
end
