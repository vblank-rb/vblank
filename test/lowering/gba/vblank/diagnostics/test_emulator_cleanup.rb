# frozen_string_literal: true

require "test_helper"
require "running_child"
require "tmpdir"

# Every console's emulator cleans up after one nobody closed: the collector takes it back before
# they weigh much, shutting it gives its memory back, and no folder of its own is left behind.
#
# An emulator holds memory Ruby cannot see, in a few small Ruby objects. One that does not tell the
# collector how much it holds grows a long run by the whole of each one it forgets, one that is
# collected and never shut keeps its memory, and one with nothing to remove its folders leaves them
# on the disk. The consoles are the kits' (Console::KITS), so a console added is asked without
# anybody remembering to.
#
# Each console is played in a Ruby of its own, with a temporary folder of its own. It opens every
# emulator there is, so it is played on the Advance's run alone, the one that builds them all.
class TestEmulatorCleanup < Minitest::Test
  include RunningChild

  MEGABYTE = 1024 * 1024
  # Dropped emulators may be alive at once while there are no more than this, or while they weigh no
  # more than MOST_HELD_BYTES between them: a small one is no reason to collect after a dozen.
  MOST_ALIVE = 6
  MOST_HELD_BYTES = 128 * MEGABYTE
  # A batch opens enough that collecting none of them would hold this much, between these bounds.
  # One that weighs less than a fifth of a megabyte is opened too few times to be told from a
  # healthy one.
  BATCH_BYTES = 256 * MEGABYTE
  FEWEST_IN_A_BATCH = 12
  MOST_IN_A_BATCH = 600
  # What the last batch may leave behind after a forced collection, over the batch before it. A
  # process keeps some of what it freed, and that levels off; a leak grows with every batch.
  MOST_KEPT_BYTES = 48 * MEGABYTE
  BATCHES = 3
  SECONDS = 120

  # Opens two at once and closes them, for what a process keeps once however many it opens. Then,
  # without a batch size, it keeps a few and reports what each weighs, in a process to itself:
  # memory a process has freed stays with it, and would hide what a later one leaks. With a batch
  # size, it opens batches, lets each emulator go, and forces a collection after each batch. It
  # reports the most that were alive at once, what the last batch added to the process, and the
  # folders there were before. Folders only: an emulator may keep a copy of its library in a file
  # there to open again.
  PLAY = <<~'RUBY'
    require "fiddle"
    require "rbconfig"
    require "tmpdir"
    require "vblank"

    def resident_bytes
      case RbConfig::CONFIG["host_os"]
      when /linux/ then File.read("/proc/self/status")[/VmRSS:\s+(\d+)/, 1].to_i * 1024
      when /mswin|mingw/
        kernel = Fiddle.dlopen("kernel32")
        itself = Fiddle::Function.new(kernel["GetCurrentProcess"], [], Fiddle::TYPE_VOIDP).call
        counters = [72].pack("L").ljust(72, "\0")
        arguments = [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT]
        Fiddle::Function.new(kernel["K32GetProcessMemoryInfo"], arguments, Fiddle::TYPE_INT).call(itself, counters, 72)
        counters.unpack1("Q", offset: 16) # WorkingSetSize
      else Integer(IO.popen(["ps", "-o", "rss=", "-p", Process.pid.to_s], &:read).strip) * 1024
      end
    end

    def folders = Dir.glob("**/*/", base: Dir.tmpdir).sort

    console, game, report, batch, batches = ARGV
    kit = VBlank::Console.for(console.to_sym)
    kit.load_emulator!
    play = lambda do
      core = kit.open_core(game, save_dir: nil)
      core.run_frame
      core
    end

    closed = [play.call, play.call]
    closed.each(&:destroy)
    if batch.nil?
      before = resident_bytes
      kept = []
      kept << play.call while kept.size < 8 && resident_bytes - before < 100 * 1024 * 1024
      answer = (resident_bytes - before) / kept.size
    else
      folders_before = folders
      batch = Integer(batch)
      alive = -> { ObjectSpace.each_object(closed.first.class).count { |core| closed.none? { |other| other.equal?(core) } } }
      every = [batch / 50, 1].max
      most_alive = 0
      marks = Integer(batches).times.map do
        batch.times do |opened|
          play.call
          most_alive = [most_alive, alive.call].max if (opened % every).zero? || opened == batch - 1
        end
        3.times { GC.start }
        resident_bytes
      end
      answer = [most_alive, marks[-1] - marks[-2], folders_before]
    end
    File.write(report, Marshal.dump(answer), mode: "wb")
  RUBY

  Console = VBlank::Console

  Console::KITS.each_key do |console|
    class_eval <<~RUBY, __FILE__, __LINE__ + 1
      def test_#{console}_emulators_nobody_closed_are_cleaned_up = assert_cleans_up(:#{console})
    RUBY
  end

  private def assert_cleans_up(console)
    each, most_alive, kept, left = play_and_drop(Console.for(console))

    problems = []
    held = most_alive * each
    if most_alive > MOST_ALIVE && held > MOST_HELD_BYTES
      problems << "#{most_alive} #{console} emulators nobody closed were alive at once, #{held / MEGABYTE} MB between them"
    end
    if kept > MOST_KEPT_BYTES
      problems << "#{console} emulators nobody closed kept #{kept / MEGABYTE} MB more after a batch of them was collected"
    end
    problems << "#{console} emulators nobody closed left #{left.size} folders behind: #{left.first(3)}" if left.any?
    assert_empty problems, problems.join("\n")
  end

  # [what one emulator weighs, the most dropped ones alive at once, what the last batch added to the
  # process, the folders still there after it ended].
  private def play_and_drop(kit)
    Dir.mktmpdir("emulator-cleanup") do |dir|
      game = write_game(kit, dir)
      temporary = File.join(dir, "tmp")
      Dir.mkdir(temporary)
      env = { "TMPDIR" => temporary, "TMP" => temporary, "TEMP" => temporary,
              "RUBY_DOS_EMULATOR_CACHE" => File.join(dir, "cache") }

      each = ask_a_child(dir, env, [kit.name.to_s, game])
      batch = (BATCH_BYTES / [each, 1].max).clamp(FEWEST_IN_A_BATCH, MOST_IN_A_BATCH)
      most_alive, kept, before = ask_a_child(dir, env, [kit.name.to_s, game], batching: [batch.to_s, BATCHES.to_s])

      [each, most_alive, kept, Dir.glob("**/*/", base: temporary).sort - before]
    end
  end

  private def ask_a_child(dir, env, played, batching: [])
    report = File.join(dir, "report")
    ruby_within(SECONDS, PLAY, *played, report, *batching, env: env)
    Marshal.load(File.binread(report))
  end

  # A game of +kit+'s console that counts and no more, written into a folder of its own, which is
  # what a DOS machine takes for its drive: the path the emulator opens.
  private def write_game(kit, dir)
    folder = File.join(dir, "game")
    Dir.mkdir(folder)
    rom = VBlank.build("CLEANUP", console: kit.name, out: nil, err: nil) do
      steps = 0
      game_loop { steps += 1 }
    end
    path = File.join(folder, "game#{kit.description.extension}")
    rom.write(path)
    kit.played_path(rom, path)
  end
end
