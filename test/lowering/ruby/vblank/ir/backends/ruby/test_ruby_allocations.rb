# frozen_string_literal: true

require "test_helper"
require "border_frame_tests"

# How many objects, and how many bytes of memory, a bordered game built as Ruby takes a frame with
# the picture and the sound wanted, and how fast it plays. The bounds are ceilings with room to
# spare, not the count itself. (test_ruby_objects_a_pass.rb holds the unbordered games to the same
# kind of ceiling.)
class TestRubyAllocations < Minitest::Test
  # GC.stat counts for the whole process, so a test playing beside this one would be counted too.
  # What keeps them apart is the Ruby run's own setting (no Ractors: one test at a time in each
  # child process), which test_ruby_objects_a_pass.rb leans on as well; this line only says the
  # test needs the main Ractor.
  runs_on_the_main_ractor!

  FRAMES = 200
  WARM_UP = 20

  # A game of the Color's size in the Advance's border whose picture is the same every frame.
  STILL = BorderFrameTests::PLAIN

  # ...and one whose picture is new every frame, so each frame's border is made again.
  MOVING = Ractor.make_shareable(VBlank.game("BORDERM", consoles: %i[gbc gba],
                                              variants: { gba: :color_screen }) do
    screen :bitmap
    across = var :across, 0
    game_loop do
      across += 1
      clear_screen :black
      fill_rect across & 127, 20, 30, 30, :red
    end
  end)

  # A game that holds a long tune on the console's own voices, picture unchanged.
  TUNE = Ractor.make_shareable(VBlank.game("BORDERT", consoles: %i[gbc gba],
                                              variants: { gba: :color_screen }) do
    screen :bitmap
    enable_sound
    song :tune do
      tempo 60
      voice(:lead) { note :C4, :whole }
      voice(:bass) { note :C3, :whole }
    end
    play_song :tune
    game_loop { clear_screen :black }
  end)

  # The same tune on the PlayStation, whose sound chip is worked out a sample at a time in the
  # runtime: every voice, 44,100 times a second.
  CHIP_TUNE = Ractor.make_shareable(VBlank.game("CHIPTUNE", consoles: %i[gba ps1]) do
    screen :bitmap
    enable_sound
    song :tune do
      tempo 60
      voice(:lead) { note :C4, :whole }
      voice(:bass) { note :C3, :whole }
    end
    play_song :tune
    game_loop { clear_screen :black }
  end)

  # A player that plays +frames+ frames, with the picture and the sound wanted, and notes what the
  # process had made, and when, at the end of each.
  class CountingPlayer
    attr_reader :objects, :bytes, :seconds

    def initialize(frames)
      @frames = frames
      @objects = []
      @bytes = []
      @seconds = []
    end

    def take_state_request = nil
    def picture_wanted? = true
    def sound_wanted? = true

    def buttons_after(_pixels, _left, _right)
      @objects << GC.stat(:total_allocated_objects)
      @bytes << GC.stat(:malloc_increase_bytes)
      @seconds << Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @objects.size < @frames ? [0] : nil
    end
  end

  Measured = Data.define(:objects, :bytes, :frames_a_second)

  # A frame's objects, bytes and speed once warmed up. Collection is held off while it plays, so the
  # memory Ruby counts toward the next one is not set back to nought part way.
  private def measured(game, console: :gba)
    player = CountingPlayer.new(FRAMES)
    GC.start
    GC.disable
    VBlank::IR::Backends::Ruby.new.live_game(game.program(console: console)).play(player)
    frames = FRAMES - 1 - WARM_UP
    seconds = player.seconds.last - player.seconds[WARM_UP]
    Measured.new(
      (player.objects.last - player.objects[WARM_UP]).fdiv(frames),
      (player.bytes.last - player.bytes[WARM_UP]).fdiv(frames),
      frames / seconds
    )
  ensure
    GC.enable
  end

  private def assert_fewer_objects_than(most, result)
    assert_operator result.objects, :<, most,
                    "objects made a frame (#{result.frames_a_second.round} frames a second)"
  end

  def test_a_bordered_frame_with_the_same_picture_makes_almost_nothing
    result = measured(STILL)

    assert_fewer_objects_than 10, result
    assert_operator result.bytes, :<, 1024, "bytes taken a frame"
  end

  # A picture that changed is put into the frame again, a row at a time: that takes an Array a row
  # and the memory of copying the picture, which the ceiling leaves room for.
  def test_a_bordered_frame_with_a_new_picture_stays_within_a_row_a_slice
    result = measured(MOVING)

    assert_fewer_objects_than 200, result
    assert_operator result.bytes, :<, 400_000, "bytes taken a frame"
  end

  # The sound of a frame is worked out with no Array of its own: which voices sound and from which
  # speaker is kept in numbers.
  def test_a_frame_of_a_tune_makes_almost_nothing
    result = measured(TUNE)

    assert_fewer_objects_than 8, result
    assert_operator result.bytes, :<, 1024, "bytes taken a frame"
  end

  # A sound chip worked out a sample at a time asks for each voice's envelope step that often, so a
  # new object each time would be thousands a frame.
  def test_a_frame_of_a_tune_on_a_sound_chip_makes_almost_nothing
    result = measured(CHIP_TUNE, console: :ps1)

    assert_fewer_objects_than 20, result
    assert_operator result.bytes, :<, 1024, "bytes taken a frame"
  end
end
