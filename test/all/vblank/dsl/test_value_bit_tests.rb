# frozen_string_literal: true

require "test_helper"

# `anybits?`, `allbits?` and `nobits?` of a number the game keeps answer as Ruby's do, as the same
# test written with `&`.
class TestValueBitTests < Minitest::Test
  # Flags 5 (0b101) asked about 4 (0b100), 2 (0b010) and 6 (0b110): Ruby's answers, by pass.
  def test_each_bit_test_answers_as_ruby_does
    played = game_player.run(
      Builder.new.then do |builder|
        builder.instance_eval do
          flags = 5
          any_four = 0
          all_four = 0
          no_four = 0
          any_two = 0
          all_six = 0
          no_two = 0
          game_loop do
            flags += 1 if pressed(:a) # a write, so that flags is a number the game keeps
            any_four += 1 if flags.anybits?(4)
            all_four += 1 if flags.allbits?(4)
            no_four += 1 if flags.nobits?(4)
            any_two += 1 if flags.anybits?(2)
            all_six += 1 if flags.allbits?(6)
            no_two += 1 if flags.nobits?(2)
          end
        end
        builder.finalize_program
        builder.program
      end, frames: 3
    )
    answers = %i[any_four all_four no_four any_two all_six no_two].map { |name| played[name] }

    assert_equal [3, 3, 0, 0, 0, 3], answers, "5.anybits?(4), 5.allbits?(4), 5.nobits?(4), 5.anybits?(2), 5.allbits?(6), 5.nobits?(2)"
  end

  def test_the_and_form_the_message_names_works
    played = game_player.run(
      Builder.new.then do |builder|
        builder.instance_eval do
          flags = 5
          hits = 0
          game_loop do
            flags += 1 if pressed(:a) # a write, so that flags is a number the game keeps
            hits += 1 if (flags & 4) != 0 && (flags & 2) == 0
          end
        end
        builder.finalize_program
        builder.program
      end, frames: 3
    )

    assert_equal 3, played[:hits]
  end
end
