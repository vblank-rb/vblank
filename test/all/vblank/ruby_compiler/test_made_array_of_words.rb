# frozen_string_literal: true

require "test_helper"

# An Array of words the game makes each pass, with an item taken from a source of its own, is
# refused in plain words where its items are joined, as a made Array of words is, and does not
# stop the build with an error of Ruby's.
class TestMadeArrayOfWords < Minitest::Test
  KEYS = %w[a b c].freeze

  private def build_made_words_game(in_scene:)
    VBlank.game("MADEWORDS", consoles: [game_console]) do
      screen :bitmap
      n = 0
      s = 0
      rows = lambda do
        random = Random.new(1)
        Array.new(3) { Array.new(2) { KEYS[random.rand(3)] }.join }
      end
      if in_scene
        scene(:a) { n = rows.call.size }
        game_loop do
          call({ 0 => :a }, number: s)
          s += 1 if pressed(:start) # a write, so that s is a number the game keeps
        end
      else
        game_loop { n = rows.call.size }
      end
    end.program
  end

  def test_words_made_in_the_loop_are_refused_in_plain_words
    error = assert_raises(VBlank::RubyCompiler::Refused) { build_made_words_game(in_scene: false) }

    assert_match(/join/, error.message)
  end

  def test_words_made_in_a_scene_are_refused_in_plain_words
    error = assert_raises(VBlank::RubyCompiler::Refused) { build_made_words_game(in_scene: true) }

    assert_match(/join/, error.message)
  end
end
