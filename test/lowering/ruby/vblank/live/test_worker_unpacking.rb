# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "vblank/live"
require "pieced_original"

# A shell's unpacking in pieces on several workers (Live::WorkerUnpacking), a Ractor each: the
# pack is byte for byte the one a single worker makes, which plays the whole routine as one
# program, and the one the all-in-one build makes. The bar the window shows adds up every worker's
# work, so it is whole at the end.
class TestWorkerUnpacking < Minitest::Test
  include PiecedOriginal

  Headless = VBlank::Live::Headless
  # Enough frames for the made-up routine to end many times over.
  FRAMES = 100_000

  private def pack_on(workers, folder)
    shell = VBlank::Original::Shell.build(pieced_port(pieced_original_nowhere(folder)), err: nil)
    device = Headless.new(frames: FRAMES)
    pack = VBlank::Live::Shell.from(shell, workers: workers).pack_from_copy("made_up.gba", COPY, device)
    [pack, device.pictures.last]
  end

  def test_three_workers_make_the_pack_one_worker_and_the_all_in_one_build_make
    Dir.mktmpdir do |folder|
      one, = pack_on(1, folder)
      three, = pack_on(3, folder)
      all_in_one = Dir.mktmpdir { |elsewhere| pieced_port(pieced_original(elsewhere)).data_pack_file }

      assert_equal one, three
      assert_equal all_in_one, three
    end
  end

  def test_the_bar_of_several_workers_is_whole_once_they_end
    Dir.mktmpdir do |folder|
      _, last = pack_on(3, folder)
      bar = VBlank::Original::Shell.build(pieced_port(pieced_original_nowhere(folder)), err: nil).facts.bar
      row = (last.height - bar.height) / 2
      across = (bar.side...(last.width - bar.side)).map { |x| last.pixels.fetch((row * last.width) + x) }

      assert_equal [bar.filled], across.uniq
    end
  end

  # A shell written out as one Ruby file carries its split (Ruby#script): read back
  # (Ruby::WrittenGame.read, as the window vblank run --shell opens reads it), its unpacking plays in
  # pieces on several workers and makes the pack the all-in-one build makes.
  def test_a_shell_written_out_unpacks_in_pieces_on_several_workers
    Dir.mktmpdir do |folder|
      path = VBlank::IR::Backends::Ruby.new.build_script(pieced_port(pieced_original_nowhere(folder)), File.join(folder, "port-ruby.rb"),
                                                          console: :gba, err: StringIO.new, shell: true)
      written = VBlank::IR::Backends::Ruby::WrittenGame.read(path).shell
      shell = VBlank::Live::Shell.new(facts: VBlank::Original::ShellFacts.from_plain(JSON.parse(written.facts)), game: "",
                                      menu: written.menu, unpackings: written.unpackings, workers: 3,
                                      worker_programs: written.worker_programs)
      pack = shell.pack_from_copy("made_up.gba", COPY, Headless.new(frames: FRAMES))

      refute_empty written.worker_programs
      assert_equal Dir.mktmpdir { |elsewhere| pieced_port(pieced_original(elsewhere)).data_pack_file }, pack
    end
  end

  # Once the unpacking has ended, so has every worker: a film copies this process to play its sides
  # (Diagnostics::Film), and copies it while nothing else is running in it.
  #
  # Ruby goes on counting a Ractor for a moment after Ractor#join has returned for it, so the count
  # is given time to fall. The seconds only catch a worker that never ends.
  def test_every_worker_has_ended_once_the_unpacking_has
    Dir.mktmpdir do |folder|
      pack_on(3, folder)
      give_up_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
      sleep 0.001 until Ractor.count == 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > give_up_at

      assert_equal 1, Ractor.count, "a worker is still running"
    end
  end
end
