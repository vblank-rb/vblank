# frozen_string_literal: true

require_relative "test_helper"
require "fiddle"

# The probe patch's records (the profiler's counts, the logs of arrivals, interrupts and sound
# writes, the watched addresses) are the core's own room on the heap, which unloading a library
# leaves as it is. Each console is a library of its own, so one that keeps its records as it is
# closed adds them to the process for good: a test process that plays many programs runs the machine
# out of memory. Every recorder here is one a test can turn on.
class TestCoreRecords < Minitest::Test
  include HandMadeProgram
  extend HandMadeProgram

  Core = RubyPS1Emulator::Core

  # The first instruction runs once, then the program loops after it.
  WATCHED_AT = HandMadeProgram::LOAD_AT
  CODE = [*ports, *forever(WATCHED_AT + 4)].freeze

  # Each recorder a probe can turn on, as a test turns it on and reads it: the first ask starts it,
  # and an ask after that copies what it kept into room of its own. The arrivals also keep a word of
  # main RAM at each, which has a table of its own.
  RECORDERS = {
    "arrivals" => ->(core) { core.watch_arrivals(WATCHED_AT => [WATCHED_AT]) },
    "interrupts" => ->(core) { core.take_raises },
    "sound writes" => ->(core) { core.take_spu_writes },
    "processor time" => ->(core) { core.take_processor_time }
  }.freeze

  # The same recorders as the core hands them over, for a console played without a Core.
  TAKES = [Core::PROCESSOR_TIME, Core::ARRIVALS, Core::RAISES, Core::SPU_WRITES].freeze

  # A count, a list of the addresses counted and a copy of them for the profiler; the watched
  # addresses, the words kept at them, a log and a copy for the arrivals; a log and a copy for the
  # interrupts and for the sound writes.
  RECORDS = 3 + 4 + 2 + 2

  # Many times what Ruby's own heap gains over these consoles, and less than any large record kept
  # once for each of them: the smallest are the profiler's counts, 6 MB a console. The small
  # records, a copy of a short list among them, are the count's to see.
  MOST_GROWTH_BYTES = 10 * 1024 * 1024
  WARM_UP_CONSOLES = 2
  CONSOLES = 8

  def setup
    @dir = Dir.mktmpdir
    @program = HandMadeProgram.write(@dir, CODE)
  end

  def teardown = FileUtils.rm_rf(@dir)

  # Asked of the core itself, on every platform. The library is held open here as well as by the
  # console, so it stays loaded once the console is closed and can still say what it holds. The
  # second console is on the same loaded library, as one is wherever closing a library does not
  # unload it.
  def test_a_closed_console_holds_none_of_its_records
    copy = RubyPS1Emulator::KeptCopy.take
    library = nil
    2.times do
      console = open_console(copy.path)
      library ||= Fiddle::Handle.new(copy.path, Fiddle::RTLD_NOW)
      record_everything(console)

      assert_equal RECORDS, records_held(library)
      console.close
      assert_equal 0, records_held(library)
    end
    open_console(copy.path).close

    assert_equal 0, records_held(library), "a console that recorded nothing gave back a record it never had"
  ensure
    library&.close
    copy&.give_back
  end

  # What a process that plays one console after another sees, a recorder at a time: the memory
  # reserved for it, most of which a record never touches, so it is not the memory in use that is
  # counted.
  RECORDERS.each do |name, record|
    define_method("test_closed_consoles_that_recorded_#{name.tr(' ', '_')}_give_their_memory_back") do
      skip "the memory reserved for a process is read on Windows and Linux only" unless reserved_bytes

      WARM_UP_CONSOLES.times { play_console(record) }
      GC.start
      before = reserved_bytes
      CONSOLES.times { play_console(record) }
      GC.start
      grown = reserved_bytes - before

      assert_operator grown, :<, MOST_GROWTH_BYTES,
                      "#{CONSOLES} closed consoles that recorded #{name} left #{grown / (1024 * 1024)} MB behind"
    end
  end

  private def open_console(library_path)
    console = RubyPS1Emulator::Frontend.new(library_path, @dir, @dir, Core::SETTINGS, Core::ANY_PIXEL_FORMAT)
    console.load_game(@program, File.binread(@program))
    console
  end

  private def record_everything(console)
    slot = (WATCHED_AT & (Core::RAM_SIZE - 1)) >> 2
    console.memory_write(Core::WATCHED, slot, "\x01".b)
    console.memory_write(Core::WATCHED_WORDS, slot * 8, [WATCHED_AT, 0].pack("L<2"))
    TAKES.each { |id| console.memory_size(id) }
    2.times { console.run }
    TAKES.each { |id| console.memory_size(id) }
  end

  private def records_held(library)
    size = Fiddle::Function.new(library["retro_get_memory_size"], [Fiddle::TYPE_INT], Fiddle::TYPE_SIZE_T)
    assert_equal 4, size.call(Core::RECORDS_HELD),
                 "this core was built from an older probe patch. Build it again with `rake compile_core`."

    data = Fiddle::Function.new(library["retro_get_memory_data"], [Fiddle::TYPE_INT], Fiddle::TYPE_VOIDP)
    data.call(Core::RECORDS_HELD)[0, 4].unpack1("L")
  end

  private def play_console(record)
    core = Core.new(@program)
    record.call(core)
    2.times { core.run_frame }
    record.call(core)
    core.destroy
  end

  # The bytes the system has set aside for this process: Windows's private bytes (PrivateUsage in
  # GetProcessMemoryInfo's PROCESS_MEMORY_COUNTERS_EX, its last field), Linux's VmData. Nil
  # elsewhere.
  private def reserved_bytes
    return windows_private_bytes if Gem.win_platform?
    return unless File.readable?("/proc/self/status")

    File.read("/proc/self/status")[/^VmData:\s+(\d+) kB/, 1].to_i * 1024
  end

  private def windows_private_bytes
    kernel = Fiddle.dlopen("kernel32.dll")
    process = Fiddle::Function.new(kernel["GetCurrentProcess"], [], Fiddle::TYPE_VOIDP)
    memory = Fiddle::Function.new(kernel["K32GetProcessMemoryInfo"],
                                  [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT)
    # Two 32 bit numbers, then nine of a pointer's size.
    counters = "\0".b * (8 + (9 * Fiddle::SIZEOF_VOIDP))
    memory.call(process.call, counters, counters.bytesize)
    counters.unpack1("J", offset: counters.bytesize - Fiddle::SIZEOF_VOIDP)
  end
end
