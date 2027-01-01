# frozen_string_literal: true

require "test_helper"

# Each screen's sprite tiles are its own to count. Video memory holds 512 sprite tiles at once, and a
# Super Nintendo's own games load a screen's with the screen, so two screens of 300 each never meet.
class TestSceneSpriteTilesOnTheSuperNintendo < Minitest::Test
  SWITCH_AT = 4

  # Three pictures of a hundred tiles found nowhere else, numbered from +first+, and their names.
  def self.declare_pictures(builder, prefix, first)
    Array.new(3) do |which|
      pieces = Array.new(100) do |at|
        number = first + (which * 100) + at
        [(at % 10) * 8, (at / 10) * 8, Array.new(64) { |pixel| 1 + ((number >> (pixel % 11)) & 1) }]
      end
      name = :"#{prefix}_#{which}"
      builder.image(name, colors: %i[transparent red blue], pieces: pieces)
      name
    end
  end

  private def two_scenes(shared: false, dispatch_inside_test: false)
    switch = SWITCH_AT
    test = self.class
    b = Builder.new
    b.instance_eval do
      screen :tiled
      first = test.declare_pictures(self, :one, 1)
      second = test.declare_pictures(self, :two, 301)
      image(:both, "#" => :white) { "########\n" * 8 } if shared
      state = 0
      tick = 0
      scene(:one) do
        sprite first.first, at: [0, 0], frames: first, rate: 2
        sprite :both, at: [100, 100] if shared
      end
      scene(:two) do
        sprite second.first, at: [0, 0], frames: second, rate: 2
        sprite :both, at: [100, 100] if shared
      end
      game_loop do
        tick += 1
        state = 1 if tick == switch
        state = 0 if tick == switch * 3
        dispatch = lambda do
          call({ 0 => :one, 1 => :two }, number: :state)
        end
        if dispatch_inside_test
          dispatch.call if tick >= 0
        else
          dispatch.call
        end
      end
    end
    b.finalize_program
    b.program
  end

  # A dispatch inside a test notes the scene number as it runs (IR::Frames), so the frame that
  # hands over shows the arriving scene's sprite, whose tiles must be in for it. The checked run
  # holds every pass to the interpreter's picture.
  def test_a_dispatch_inside_a_test_shows_each_sprite_in_its_own_tiles
    game_player.run(two_scenes(dispatch_inside_test: true), frames: SWITCH_AT * 5)
    pass
  end

  # A scene written as a class: its sprite faces one of three pictures of a hundred tiles.
  class ShowOne < VBlank::Scene
    def initialize(names, x)
      screen :tiled
      @sprite = sprite names.first, at: [x, 0], facing: { a: names[0], b: names[1], c: names[2] }
      @n = 0
    end

    def update
      @n += 1
      @sprite.face :b if @n == 3
    end
  end

  # A scene written as a class notes its number as the pass ends, so the pass that hands over shows
  # the arriving scene's sprites, whose tiles must go in for it.
  def test_a_scene_class_run_from_a_case_shows_its_own_tiles_on_its_first_pass
    game = VBlank.game("HELD", consoles: %i[snes]) do
      screen :tiled
      one = scene ShowOne, TestSceneSpriteTilesOnTheSuperNintendo.declare_pictures(self, :one, 1), 0
      two = scene ShowOne, TestSceneSpriteTilesOnTheSuperNintendo.declare_pictures(self, :two, 301), 40
      place = :one
      tick = 0
      game_loop do
        tick += 1
        case place
        when :one
          one.update
          place = :two if tick == 5
        when :two
          two.update
          place = :one if tick == 12
        end
      end
    end
    game_player.run(game.build_rom(console: :snes, out: nil, err: nil).built.source_program, frames: 25)
    pass
  end

  # The checked run holds every pass to the interpreter's picture, so a wrong tile in either scene
  # fails at the pass it shows.
  def test_two_scenes_of_three_hundred_tiles_each_show_their_own
    game_player.run(two_scenes, frames: SWITCH_AT * 5)
    pass
  end

  # The scene the game opens on has its tiles from power-on, so its first pass has nothing to load
  # and a game's frames count from where they would.
  def test_the_opening_scene_loads_nothing_on_its_first_pass
    test = self.class
    b = Builder.new
    b.instance_eval do
      screen :tiled
      first = test.declare_pictures(self, :one, 1)
      second = test.declare_pictures(self, :two, 301)
      opened = -1
      state = 0
      tick = 0
      scene(:one) { sprite first.first, at: [0, 0], frames: first, rate: 2 }
      scene(:two) { sprite second.first, at: [0, 0], frames: second, rate: 2 }
      game_loop do
        tick += 1
        opened = frames_since_power_on if tick == 2
        state = 1 if tick == 5
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end
    b.finalize_program

    game_player.run(b.program, frames: 8)
    pass
  end

  def test_a_picture_both_scenes_show_stays_in_video_memory
    screen = game_player.run(two_scenes(shared: true), frames: SWITCH_AT * 5).screen

    assert_equal 0x7FFF, screen.pixel(102, 102)
  end
end
