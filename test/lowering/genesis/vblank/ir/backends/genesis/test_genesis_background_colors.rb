# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A background drawn with other colours (`draw_with`) on a Genesis: every list its tiles were drawn from keeps a
# palette of its own, which the cartridge writes the colours of the list the game names over, in the blank, with
# its tiles made of places in their own list. Each test plays the game on the cartridge and the interpreter
# together (Genesis::CheckedRun).
class TestGenesisBackgroundColors < Minitest::Test
  include CompiledProgram

  Genesis = VBlank::IR::Backends::Genesis

  OWN = %i[transparent red green].freeze
  OPTIONS = VBlank::Cartridge::Options.new(console: :genesis)

  # A tile of two colours, the left half the first place of its list and the right half the second.
  BAR = Array.new(64) { |i| (i % 8) < 4 ? :red : :green }.freeze

  def test_a_wall_told_to_draw_with_other_lists_in_turn_shows_each_on_the_frame_the_game_says
    run = checked(compiled_program(options: OPTIONS) do
      screen :tiled
      image :bar, width: 8, height: 8, data: BAR, colors: OWN
      colors :warm, [:transparent, :yellow, :orange]
      colors :cold, [:transparent, :cyan, :blue]
      tiles :wall, "#" => :bar
      rays = background :rays, tiles: :wall, map: Array.new(20) { "#" * 30 }
      step = 0
      game_loop do
        step += 1
        rays.draw_with %i[warm cold], showing: step % 4
      end
    end, frames: 10)

    # Pass 10 said 10 % 4 = 2, which names no list: the wall's own.
    assert_equal shown(:red), run.screen.pixel(1, 1)
    assert_equal shown(:green), run.screen.pixel(5, 1)
  end

  def test_the_lists_a_wall_is_drawn_from_are_stepped_together
    run = checked(compiled_program(options: OPTIONS) do
      screen :tiled
      image :bar, width: 8, height: 8, data: BAR, colors: OWN
      colors :sea, %i[transparent red green]
      colors :sky, %i[transparent blue white]
      colors :sea0, %i[transparent orange yellow]
      colors :sky0, %i[transparent yellow orange]
      image :water, width: 8, height: 8, data: BAR, colors: :sea
      image :cloud, width: 8, height: 8, data: BAR.map { |c| c == :red ? :blue : :white }, colors: :sky
      tiles :scenery, "~" => :water, "o" => :cloud
      backdrop = background :backdrop, tiles: :scenery, map: Array.new(20) { ("~" * 15) + ("o" * 15) }
      game_loop do
        backdrop.draw_with({ sea: %i[sea0], sky: %i[sky0] }, showing: 0)
      end
    end, frames: 8)

    assert_equal [shown(:orange), shown(:yellow)], [run.screen.pixel(1, 1), run.screen.pixel(121, 1)]
  end

  def test_a_wall_in_a_scene_of_its_own_is_drawn_with_the_list_the_scene_names
    checked(compiled_program(options: OPTIONS) do
      screen :tiled
      image :bar, width: 8, height: 8, data: BAR, colors: OWN
      colors :warm, [:transparent, :yellow, :orange]
      tiles :wall, "#" => :bar
      state = var :state, 0
      tick = var :tick, 0
      hall_rays = cellar_rays = nil # locals of the game block, which a scene's own lines set
      scene :hall do
        hall_rays = background :rays, tiles: :wall, map: Array.new(20) { "#" * 30 }
        hall_rays.draw_with :warm
      end
      scene :cellar do
        cellar_rays = background :rays, tiles: :wall, map: Array.new(20) { "# " * 15 }
        cellar_rays.draw_with :own
      end
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 7
        call({ 0 => :hall, 1 => :cellar }, number: :state)
      end
    end, frames: 9)
  end

  # Five lists on one screen, more than the four palettes: the fifth shares a palette with one of the
  # others, at places of its own past that list's. The wall is red for the first passes, every list told
  # its other colours, then each list's own; the checked run holds every pass to the interpreter.
  def test_more_lists_than_a_genesis_has_palettes_for_share_them
    run = checked(compiled_program(options: OPTIONS) do
      screen :tiled
      image :bar, width: 8, height: 8, data: BAR, colors: OWN
      FIVE.zip(FIVE_COLORS).each_with_index do |(name, color), n|
        colors name, [:transparent, *Array.new(1, color)]
        colors :"alt#{n}", [:transparent, *Array.new(1, :red)]
        image :"tile#{n}", width: 8, height: 8, data: Array.new(64) { color }, colors: name
      end
      tiles :wall, **FIVE.each_index.to_h { |n| [(97 + n).chr, :"tile#{n}"] }
      rays = background :rays, tiles: :wall, map: Array.new(20) { "abcde" * 6 }
      step = var :step, 0
      game_loop do
        rays.draw_with(FIVE.each_with_index.to_h { |name, n| [name, [:"alt#{n}"]] }, showing: step / 4)
        step.store!(step + 1)
      end
    end, frames: 8)

    assert_equal FIVE_COLORS.map { |color| shown(color) }, (0...5).map { |n| run.screen.pixel((n * 8) + 1, 1) }
  end

  def test_lists_too_long_to_share_a_palette_are_refused_in_words
    error = assert_raises(VBlank::IR::Backends::NotMadeYet) do
      Genesis.new.build(compiled_program(options: OPTIONS) do
      screen :tiled
      image :bar, width: 8, height: 8, data: BAR, colors: OWN
      FIVE.zip(FIVE_COLORS).each_with_index do |(name, color), n|
        colors name, [:transparent, *Array.new(8, color)]
        colors :"alt#{n}", [:transparent, *Array.new(8, :red)]
        image :"tile#{n}", width: 8, height: 8, data: Array.new(64) { color }, colors: name
      end
      tiles :wall, **FIVE.each_index.to_h { |n| [(97 + n).chr, :"tile#{n}"] }
      rays = background :rays, tiles: :wall, map: Array.new(20) { "abcde" * 6 }
        rays.draw_with(FIVE.each_with_index.to_h { |name, n| [name, [:"alt#{n}"]] }, showing: 0)
        game_loop { nil }
      end)
    end

    assert_match(/more than the four a Genesis holds/, error.message)
  end

  FIVE = %i[l0 l1 l2 l3 l4].freeze
  FIVE_COLORS = %i[blue yellow cyan orange magenta].freeze

  private

  def shown(color) = VBlank::Testing.shown(color)

  def checked(program, frames:) = Genesis::CheckedRun.new.run(program, frames: frames)
end
