# frozen_string_literal: true

require "test_helper"
require "dsl_verbs"

# A game asks its console what it can do while it is built, and lays itself out on the answers.
# The docs tell a few questions, in the comment on `console`: each one has an answer on every
# console.
class TestConsoleQuestions < Minitest::Test
  include DslVerbs

  # Each console's answers, in the order of QUESTIONS.
  QUESTIONS = %i[list_colors sprites backgrounds blends mixes_by_half].freeze
  ANSWERS = {
    gba: [16, 128, 4, true, false], gbc: [4, 40, 1, false, false], snes: [16, 128, 2, false, true],
    genesis: [16, 80, 2, false, false], ps1: [256, 512, 4, false, true], dos: [256, 256, 4, false, false]
  }.freeze

  private def game
    VBlank.game "ASKS", consoles: ANSWERS.keys do
      screen :bitmap
      colors = sprites = backgrounds = blends = half = 0
      game_loop do
        colors = console.list_colors
        sprites = console.sprites
        backgrounds = console.backgrounds
        blends = console.blends ? 1 : 0
        half = console.mixes_by_half ? 1 : 0
      end
    end
  end

  def test_each_console_build_gets_that_consoles_answers
    run = game_player.run(game.program(console: game_console), frames: 3)

    expected = ANSWERS.fetch(game_console).map { |answer| { true => 1, false => 0 }.fetch(answer, answer) }
    assert_equal expected, %i[colors sprites backgrounds blends half].map { |name| run[name] }
  end

  def test_the_docs_tell_these_questions_and_no_others
    told = dsl_verb_definitions.fetch(:console).comment.join("\n").scan(/`console\.(\w+)`/).flatten.uniq

    assert_equal QUESTIONS.map(&:to_s).sort, told.sort
  end
end
