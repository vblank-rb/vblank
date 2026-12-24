# frozen_string_literal: true

require "test_helper"

# MORE COLOURS THAN THE CARD'S PALETTE HOLDS. One scene with more colours than a palette holds can never be
# shown, so the build says so; scenes that each fit, and are over only together, are something the build does
# not make yet (a palette changed as a scene comes up), which a test run counts as a skip.
class TestDOSPalette < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A colour for each number, no two the same.
  private def shade(number) = VBlank::Graphics::Color.rgb(number % 32, (number / 32) % 32, 5)

  private def painting(first, count)
    ->(game) { (first...(first + count)).each { |number| game.fill_rect(number % 300, 0, 1, 1, shade(number)) } }
  end

  private def build(counts)
    paint = counts.each_with_index.map { |count, at| painting(at * 400, count) }
    program = VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      state = 0
      paint.each_with_index do |one, at|
        scene(:"room#{at}") { one.call(self) }
      end
      game_loop do
        state += 1 if pressed(:a) # a write, so that state is a number the game keeps
        call paint.each_index.to_h { |at| [at, :"room#{at}"] }, number: :state
      end
    end.program(console: :dos)
    DOS.new.build(program)
  end

  def test_one_scene_of_more_colours_than_the_palette_holds_is_refused_for_good
    error = assert_raises(DOS::LoweringError) { build([300]) }

    refute_kind_of VBlank::IR::Backends::NotMadeYet, error
    assert_match(/300 colours/, error.message)
  end

  def test_two_scenes_that_each_fit_but_not_together_are_not_made_yet
    error = assert_raises(DOS::LoweringError) { build([150, 150]) }

    assert_kind_of VBlank::IR::Backends::NotMadeYet, error
    assert_match(/colours of all scenes together/, error.part)
  end

  def test_one_scene_over_the_palette_among_others_is_refused_for_good
    error = assert_raises(DOS::LoweringError) { build([100, 300]) }

    refute_kind_of VBlank::IR::Backends::NotMadeYet, error
  end
end
