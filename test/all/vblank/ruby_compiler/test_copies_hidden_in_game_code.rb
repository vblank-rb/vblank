# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A game's helper for reading its original, which asks whether the build is a shell's.
module CopyAsker
  def self.answer = VBlank::Original.copies_hidden? ? 1 : 2
end

# `VBlank::Original.copies_hidden?` answers for the build that is running: whether it is a shell's.
# Code that runs as the game plays is refused with words of its own, which say where to ask.
class TestCopiesHiddenInGameCode < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "CopyAsker"]

  FIX = /says whether this build is a shell's.*do not branch on .* Read the value you need above the unpacking routine/m

  def test_asked_in_the_loop_is_refused_with_what_to_do
    refused("asked in the loop", FIX) do
      n = 0
      game_loop do
        n += 1 if VBlank::Original.copies_hidden?
      end
    end
  end

  def test_asked_by_a_helper_the_loop_calls
    refused("asked by a helper", FIX) do
      n = 0
      game_loop do
        n += CopyAsker.answer
      end
    end
  end

  def test_the_words_are_not_the_generic_ones
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        n = 0
        game_loop do
          n += 1 if VBlank::Original.copies_hidden?
        end
      end
    end

    refute_match(/built only part of Ruby|method of VBlank's own/, error.message)
  end

  def test_asked_above_the_game_verbs_and_kept
    agrees("asked in setup", reads: %i[n], passes: 3) do
      hidden = VBlank::Original.copies_hidden?
      step = hidden ? 10 : 1
      n = 0
      game_loop do
        n += step
      end
    end
  end
end
