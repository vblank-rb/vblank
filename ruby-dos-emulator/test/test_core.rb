# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

# A program made by hand runs in DOSBox and what it did is read back: the colour it filled the screen
# with, the card's memory, palette and mode, and a key pressed on the keyboard.
class TestCore < Minitest::Test
  include HandMadeProgram

  MAGENTA_INDEX = 5 # the default palette's colour 5, which a mode 13h program starts with
  MAGENTA_6_BIT = [42, 0, 42].freeze # 2Ah of 3Fh red, none green, 2Ah blue
  MAGENTA = 0xAA00AA # the same colour in 8 bits a channel

  private def played(program, frames)
    written(program) do |path|
      core = RubyDOSEmulator::Core.new(path)
      frames.times { core.run_frame }
      yield core
    ensure
      core&.destroy
    end
  end

  # Each machine is a copy of the library of its own, and a shut machine leaves none behind. Windows
  # deletes no library that is loaded, so there the copy can only go once the machine is shut.
  def test_a_shut_machine_leaves_no_copy_of_the_core
    copies = -> { Dir.glob("ruby-dos-emulator-core-#{Process.pid}-*", base: Dir.tmpdir) }
    before = copies.call

    played(fill_screen(MAGENTA_INDEX), 1) { nil }

    assert_empty copies.call - before
  end

  # Windows deletes no library that is loaded, so a process that ends with its machine running leaves its
  # copy behind, and the next machine of any process deletes it.
  def test_windows_deletes_the_copy_a_process_that_is_gone_left_behind
    skip "a system that deletes a loaded library leaves no copy behind" unless Gem.win_platform?

    Dir.mktmpdir("core-copies") do |folder|
      written(fill_screen(MAGENTA_INDEX)) do |program|
        first = play_and_leave_running(program, folder)
        left = Dir.children(folder)
        assert_equal 1, left.grep(/core-#{first}-/).size, "the first process left its copy"

        wait_until_gone(first)
        second = play_and_leave_running(program, folder)

        assert_empty Dir.children(folder).grep(/core-#{first}-/)
        assert_equal 1, Dir.children(folder).grep(/core-#{second}-/).size
      end
    end
  end

  # Another machine of a process that still runs may be about to load its copy.
  def test_a_new_machine_leaves_the_copy_of_a_process_that_still_runs
    Dir.mktmpdir("core-copies") do |folder|
      written("library") do |library|
        first = RubyDOSEmulator::CoreCopy.make(library, folder: folder)
        RubyDOSEmulator::CoreCopy.make(library, folder: folder)

        assert_path_exists first.path
      end
    end
  end

  # Plays +program+ in a Ractor of a process of its own, whose temporary files are in +folder+, and ends it
  # with the machine running. Returns the process's id.
  private def play_and_leave_running(program, folder)
    lib = File.expand_path("../lib", __dir__)
    script = <<~'SCRIPT'
      require "ruby_dos_emulator"
      made = Ractor.new(ARGV.fetch(0).freeze) do |program|
        core = RubyDOSEmulator::Core.new(program)
        5.times { core.run_frame }
        Process.pid
      end
      puts made.value
    SCRIPT
    environment = { "TMPDIR" => folder, "TMP" => folder, "TEMP" => folder }
    output, status = Open3.capture2e(environment, RbConfig.ruby, "-I", lib, "-e", script, program)

    assert status.success?, "the process ended with #{status}:\n#{output.lines.last(20).join}"
    Integer(output.lines.last)
  end

  # Windows keeps a process that has ended for a moment, while something still holds it.
  private def wait_until_gone(pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    loop do
      Process.kill(0, pid)
      flunk "process #{pid} is still there" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.05
    end
  rescue Errno::ESRCH
    nil
  end

  # A program that is stopped has closed nothing. A file the machine left open could not be deleted on
  # Windows, and the next run on the folder would find it.
  def test_a_shut_machine_has_closed_the_files_the_program_left_open
    written(make_a_file_and_keep_it_open) do |path|
      first = RubyDOSEmulator::Core.new(path)
      30.times { first.run_frame }
      refute_nil first.drive_file("OUT.BIN"), "the program made its file"
      first.destroy

      second = RubyDOSEmulator::Core.new(path)

      assert_nil second.drive_file("OUT.BIN")
      second.destroy
    end
  end

  # Its program has not run, and destroying the machine must not run it.
  def test_a_machine_shut_before_its_first_frame_runs_none_of_the_program
    written(make_a_file_and_keep_it_open) do |path|
      RubyDOSEmulator::Core.new(path, in_place: true).destroy

      refute_path_exists File.join(File.dirname(path), "OUT.BIN")
    end
  end

  # A device is no file of the host's, and its driver is shut down before DOS is, so closing it then
  # calls through what is gone. In a process of its own, since a machine that gets this wrong ends the
  # process.
  def test_a_machine_is_shut_while_the_program_holds_a_device_open
    written(open_the_ems_device) do |program|
      script = <<~'SCRIPT'
        require "ruby_dos_emulator"
        core = RubyDOSEmulator::Core.new(ARGV.fetch(0))
        30.times { core.run_frame }
        opened = core.peek(0x600, 1).getbyte(0)
        core.destroy
        puts opened
      SCRIPT
      lib = File.expand_path("../lib", __dir__)
      output, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script, program)

      assert status.success?, "the process ended with #{status}:\n#{output.lines.last(20).join}"
      assert_equal "1", output.lines.last.to_s.strip, "the program opened the device"
    end
  end

  def test_the_screen_is_the_colour_the_program_filled_it_with
    played(fill_screen(MAGENTA_INDEX), 20) do |core|
      picture = core.picture

      assert_equal [320, 200], [picture.width, picture.height]
      assert_equal [MAGENTA], picture.pixels.uniq
    end
  end

  def test_video_memory_holds_an_index_for_each_pixel_and_the_palette_says_its_colour
    played(fill_screen(MAGENTA_INDEX), 20) do |core|
      assert_equal [MAGENTA_INDEX], core.chained_pixels.bytes.uniq
      assert_equal 64_000, core.chained_pixels.bytesize
      assert_equal MAGENTA_6_BIT, core.palette.fetch(MAGENTA_INDEX)
    end
  end

  def test_the_card_says_it_is_drawing_320_by_200
    played(fill_screen(MAGENTA_INDEX), 20) do |core|
      assert_equal [320, 200], [core.vga_state.width, core.vga_state.height]
    end
  end

  def test_a_frame_is_one_picture_of_a_mode_13h_screen
    played(fill_screen(MAGENTA_INDEX), 20) do |core|
      assert_in_delta 70.0, core.fps, 0.5
    end
  end

  def test_a_key_pressed_is_what_the_keyboard_port_says_until_it_is_let_go
    played(copy_keyboard_port, 5) do |core|
      core.press(%i[z])
      5.times { core.run_frame }

      assert_equal 0x2C, core.peek(0x600, 1).getbyte(0), "the scan code of Z being pressed"

      core.press([])
      5.times { core.run_frame }

      assert_equal 0xAC, core.peek(0x600, 1).getbyte(0), "the scan code of Z being let go"
    end
  end

  def test_a_key_a_dos_keyboard_does_not_have_is_refused
    played(fill_screen(0), 0) do |core|
      assert_raises(ArgumentError) { core.press(%i[fire]) }
    end
  end

  def test_a_library_without_the_probe_patch_is_refused_saying_so
    not_a_core = $LOADED_FEATURES.grep(/ruby_dos_emulator_ext\.(bundle|so)\z/).first # a library that loads and has none of the functions
    setting = RubyDOSEmulator::CoreLibrary::SETTING
    kept = ENV.fetch(setting, nil)
    ENV[setting] = not_a_core

    error = written(fill_screen(0)) { |path| assert_raises(LoadError) { RubyDOSEmulator::Core.new(path) } }

    assert_includes error.message, "without this gem's probe patch"
  ensure
    ENV[setting] = kept
  end

  def test_two_machines_in_one_process_do_not_see_each_other
    played(fill_screen(MAGENTA_INDEX), 20) do |first|
      played(fill_screen(1), 20) do |second|
        assert_equal [MAGENTA], first.picture.pixels.uniq
        refute_equal first.picture.pixels.uniq, second.picture.pixels.uniq
      end
    end
  end

  def test_the_sound_made_is_pairs_of_samples
    played(fill_screen(0), 10) do |core|
      sound = core.take_audio

      assert_operator sound.size, :>, 0
      assert_equal 2, sound.first.size
    end
  end

  def test_a_write_to_the_adlib_is_logged_with_its_register_and_value_and_the_frame
    played(write_adlib_register(0xB0, 0x2A), 6) do |core|
      writes = core.take_opl_writes

      assert_equal [[0xB0, 0x2A]], writes.map { |write| write.values_at(1, 2) }
      assert_operator writes.first.first, :<=, 6
      assert_empty core.take_opl_writes, "a write is given once"
    end
  end
end
