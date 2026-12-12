# Pure Ruby reproduction, no VBlank: a Ractor that calls each of M different methods of one class
# once. Each first call of a method stores a new entry in the class's call-cache table, and with
# more than one Ractor alive Ruby copies the WHOLE table to do it (vm_populate_cc ->
# rb_vm_cc_table_dup, vm_insnhelper.c), so the memory taken grows with M squared.
# usage: ruby ractor_calls.rb ractor|main|ractor_after [methods]
mode = ARGV[0] || "ractor"
count = (ARGV[1] || "6000").to_i
source = +"def go\n  s = 0\n"
count.times { |i| source << "  s += m#{i}\n" }
source << "  s\nend\n"
count.times { |i| source << "def m#{i} = #{i}\n" }
source.freeze
rss = -> { `ps -o rss= -p #{Process.pid}`.to_i / 1024 }
Warning[:experimental] = false
klass = Class.new { class_eval(source, "(game)") }
klass = Ractor.make_shareable(klass) if mode != "main"
th =
  if mode == "main"
    Thread.new { klass.new.go }
  else
    Thread.new { Ractor.new(klass) { |k| k.new.go }.value }
  end
peak = 0
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
while th.alive?
  sleep 0.2
  peak = [peak, rss.call].max
end
th.join
puts "#{mode} methods=#{count} secs=#{(Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(1)} " \
     "PEAK #{peak} MB, end #{rss.call} MB, gc runs #{GC.count}"
