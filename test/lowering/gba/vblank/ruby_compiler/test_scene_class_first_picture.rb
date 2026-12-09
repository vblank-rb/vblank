# frozen_string_literal: true

require "test_helper"
require "stringio"

# The game's step and the screen it is on, which the scenes below read and set.
class FirstPictureClock
  attr_accessor :step, :state

  def initialize
    @step = 0
    @state = 0
  end
end

# A screen with nothing on it that hands over to the next at step 3.
class FirstPictureTitle < VBlank::Scene
  def initialize(clock) = @clock = clock

  def update
    @clock.state = 1 if @clock.step == 3
  end
end

# A screen whose sprite is declared in `initialize`, and that hands back at step 6.
class FirstPicturePlay < VBlank::Scene
  def initialize(clock)
    @clock = clock
    sprite :block, at: [40, 40]
  end

  def update
    @clock.state = 0 if @clock.step == 6
  end
end

# On which frame the first picture of a scene shows after the screen before it hands over, as a scene class and as a scene
# block, on the interpreter and on the cartridge. The scene block is the interpreter's own answer for a switch: its sprite is
# gated by the number the game set when the title handed over. A scene class has no such number to read before its `update`
# runs, so what it declares shows from the pass its `update` first runs, and the framework draws it a frame after that.
class TestSceneClassFirstPicture < Minitest::Test
  runs_on_the_main_ractor!

  RED = VBlank::Graphics::Color.resolve(:red)
  SPOT = [44, 44].freeze
  FRAMES = 12

  # The title hands over at the end of pass 3, so the scene's first pass is 4.
  HANDS_OVER_AT = 3

  CLASS_GAME = VBlank.game("FIRSTPIC", consoles: %i[gba], plain_ruby: :compiled) do
    screen :tiled
    image(:block, "#" => :red) { "########\n" * 8 }
    clock = FirstPictureClock.new
    title = scene FirstPictureTitle, clock
    play = scene FirstPicturePlay, clock
    game_loop do
      current = clock.state.zero? ? title : play
      current.update
      clock.step += 1
    end
  end

  BLOCK_GAME = VBlank.game("FIRSTPIC", consoles: %i[gba], plain_ruby: :compiled) do
    screen :tiled
    image(:block, "#" => :red) { "########\n" * 8 }
    step = 0
    state = 0
    scene(:title) { state = 1 if step == 3 }
    scene(:play) do
      sprite :block, at: [40, 40]
      state = 0 if step == 6
    end
    game_loop do
      case state
      when 0 then call :title
      when 1 then call :play
      end
      step += 1
    end
  end

  # The frames, counted from 0, on which the sprite is on the interpreter's screen.
  private def interpreter_frames_shown(game)
    player = game_player
    seen = []
    player.each_vblank { seen << (player.screen.pixel(*SPOT) == RED) }
    player.run(game.program, frames: FRAMES)
    seen.each_index.select { |frame| seen[frame] }
  end

  # The frame, counted from 0 as the interpreter's are, on which the sprite is first on the cartridge's screen: the
  # emulator's run of n frames ends on the frame numbered n - 1.
  private def cartridge_first_frame_shown(game)
    rom = game.build_rom(out: StringIO.new, err: StringIO.new)
    (1..FRAMES).find { |frames| assert_emulator_loads_rom(rom, frames: frames).pixel_is?(*SPOT, :red) } - 1
  end

  def test_a_scene_block_shows_its_sprite_two_frames_after_the_game_set_its_number
    assert_equal [HANDS_OVER_AT + 2, HANDS_OVER_AT + 3, HANDS_OVER_AT + 4], interpreter_frames_shown(BLOCK_GAME)
  end

  def test_a_scene_class_shows_its_sprite_two_frames_after_its_update_first_runs
    assert_equal [HANDS_OVER_AT + 3, HANDS_OVER_AT + 4, HANDS_OVER_AT + 5], interpreter_frames_shown(CLASS_GAME)
  end

  def test_the_cartridge_shows_a_scene_class_sprite_on_the_frame_the_interpreter_does
    assert_equal interpreter_frames_shown(CLASS_GAME).first, cartridge_first_frame_shown(CLASS_GAME)
  end

  def test_the_cartridge_shows_a_scene_block_sprite_on_the_frame_the_interpreter_does
    assert_equal interpreter_frames_shown(BLOCK_GAME).first, cartridge_first_frame_shown(BLOCK_GAME)
  end
end
