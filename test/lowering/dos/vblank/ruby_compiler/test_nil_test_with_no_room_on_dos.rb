# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "fileutils"
require "stringio"
require "tmpdir"

# What a nil test's other side holds joins the game only once the test is played, and a console may
# have no room for it. DOS finds that out only as it lays the program out. The game is built as a
# 16-bit DOS program, whose pictures are one segment of 64K, so a few big ones are past its room.
class TestNilTestWithNoRoomOnDOS < Minitest::Test
  runs_on_the_main_ractor! # keeps what a build read, for the whole process

  def setup
    @folder = Dir.mktmpdir("no-room-test")
    @readings = File.join(@folder, "readings")
  end

  def teardown = FileUtils.rm_rf(@folder)

  # A game whose +pictures+ big pictures are drawn only on the side taken before `me` is made. Where
  # +always+, they are drawn anyway. Where +hashed+, a Hash holds a number or nil.
  def build_with(pictures, always: false, hashed: false)
    names = Array.new(pictures) { |i| :"big#{i}" }
    readings = @readings
    VBlank.build("ROOM", console: :dos, variant: :sixteen_bit, out: StringIO.new, err: StringIO.new) do
      File.write(readings, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      names.each_with_index do |name, k|
        image(name, "#" => :white, "." => :red) do
          Array.new(64) { |y| Array.new(64) { |x| ((x * y * (k + 2)) + (x * (k + 3)) + (y * y)) % 7 < 3 ? "#" : "." }.join }.join("\n")
        end
      end
      pass = 0
      me = nil
      names.each_with_index { |name, at| sprite name, at: [at * 9, 90] } if always
      func(:make) { me = sprite :dot, at: [3, 4] }
      func :look do
        if me
          me.x += 1
        else
          names.each_with_index { |name, at| sprite name, at: [at * 9, 90] }
        end
      end
      game_loop do
        pass += 1
        call :make if pass == 1
        call :look
        h = { at: (pass if pass > 2) } if hashed
        draw_number h[:at] || 0, 0, 0, :white if hashed
      end
    end
  end

  def test_a_side_the_console_has_no_room_for_leaves_the_test_answered_by_the_build
    refused = assert_raises(VBlank::BuildError) { build_with(24, always: true) }

    assert_match(/sprite|picture|memory|room/, refused.message)
    refute_nil build_with(24)
  end

  # Such a Hash is built only in a game that plays its nil tests
  # (UnmadeHandles#refuse_without_tests!), so there is no build to go back to, and what is told is
  # that the console has no room.
  def test_a_game_that_wants_its_nil_tests_played_is_told_that_the_console_has_no_room
    refute_nil build_with(1, hashed: true)
    refused = assert_raises(VBlank::BuildError) { build_with(24, hashed: true) }

    assert_match(/sprite|picture|memory|room/, refused.message)
    refute_match(/cannot run on the console yet/, refused.message)
  end

  # What the build went back to is what is kept, so an unchanged game does not try the tests again.
  def test_the_next_build_of_the_unchanged_game_starts_from_the_one_that_fits
    rounds = Array.new(2) do
      FileUtils.rm_f(@readings)
      VBlank::RubyCompiler::KnownSeed.with(folder: @folder) do
        VBlank::Live::BuildInputs.recording(game_folder: @folder) { build_with(24) }
      end
      File.size(@readings)
    end

    assert_operator rounds.first, :>, 1
    assert_equal 1, rounds.last
  end
end
