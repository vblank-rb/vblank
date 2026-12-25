# frozen_string_literal: true

require "fiddle"
require_relative "test_helper"

# A Core nobody destroyed, one a Verifier or a probe let go of. bsnes holds well over a hundred
# megabytes of its own for each console, which Ruby cannot see: the Core is a few small objects.
# Left to itself the collector runs when the objects are many, so a run that plays many games
# held a console for each until the machine swapped. The frontend tells the collector what each
# console holds, so letting a Core go brings a collection and its finalizer shuts the console.
class TestCoreMemory < Minitest::Test
  include HandMadeCartridge

  CORES = 12
  # Well under CORES: the collector runs while they are made, so only the latest few are alive.
  MOST_ALIVE = 6
  # What eight consoles may leave behind between them, far under what one console logs take.
  MOST_GROWN_BYTES = 100_000_000

  def test_cores_nobody_destroyed_are_collected_while_more_are_made
    Dir.mktmpdir do |dir|
      rom = HandMadeCartridge.write(dir, [0x80, 0xFE])
      CORES.times { make_and_drop(rom) }

      alive = ObjectSpace.each_object(RubySNESEmulator::Core).count

      assert_operator alive, :<=, MOST_ALIVE, "#{alive} of #{CORES} consoles were still held, none of them destroyed"
    end
  end

  # The probe keeps its counts and logs on the heap, which unloading a copy of the core
  # leaves as it is, so each destroyed console must free them or a process that plays
  # many games runs out of memory. The first consoles are played before the count, for
  # what a process holds once however many it makes.
  def test_a_destroyed_core_frees_what_its_logs_held
    Dir.mktmpdir do |dir|
      rom = HandMadeCartridge.write(dir, [0x80, 0xFE])
      2.times { play_with_every_log(rom) }
      before = committed_bytes
      8.times { play_with_every_log(rom) }
      grown = committed_bytes - before

      assert_operator grown, :<, MOST_GROWN_BYTES, "eight destroyed consoles left the process #{grown / 1_000_000} MB larger"
    end
  end

  private def play_with_every_log(rom)
    core = RubySNESEmulator::Core.new(rom)
    core.take_processor_time
    core.take_sound_writes
    core.take_port_reads
    core.take_timer_ticks
    core.take_timer_looks
    core.take_timer_states
    core.log_arrivals_at(0x8000)
    core.take_arrivals
    core.run_frame
    core.destroy
  end

  # The memory this process has been promised, touched or not, which is what runs out.
  private def committed_bytes
    case RbConfig::CONFIG["host_os"]
    when /mswin|mingw/ then windows_committed_bytes
    when /linux/ then File.read("/proc/self/status")[/VmSize:\s+(\d+)/, 1].to_i * 1024
    else Integer(IO.popen(["ps", "-o", "vsz=", "-p", Process.pid.to_s], &:read).strip) * 1024
    end
  end

  # PagefileUsage of GetProcessMemoryInfo, its PROCESS_MEMORY_COUNTERS 72 bytes long on 64 bits.
  private def windows_committed_bytes
    kernel = Fiddle.dlopen("kernel32")
    itself = Fiddle::Function.new(kernel["GetCurrentProcess"], [], Fiddle::TYPE_VOIDP).call
    counters = [72].pack("L").ljust(72, "\0")
    arguments = [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT]
    Fiddle::Function.new(kernel["K32GetProcessMemoryInfo"], arguments, Fiddle::TYPE_INT).call(itself, counters, 72)
    counters.unpack1("Q", offset: 56)
  end

  private def make_and_drop(rom)
    core = RubySNESEmulator::Core.new(rom)
    core.run_frame
    nil
  end
end
