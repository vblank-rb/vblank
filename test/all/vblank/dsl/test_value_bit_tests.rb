# frozen_string_literal: true

require "test_helper"

# `anybits?`, `allbits?` and `nobits?` are not answered by a number the game keeps on the old front end
# (`plain_ruby: :rewritten`). Asking one says so in plain words and names the `&` form that does the
# same, instead of Ruby's "undefined method".
class TestValueBitTests < Minitest::Test
  def test_each_bit_test_names_the_and_form
    asks = { anybits?: ->(flags) { flags.anybits?(4) }, allbits?: ->(flags) { flags.allbits?(4) }, nobits?: ->(flags) { flags.nobits?(4) } }
    forms = { anybits?: /\(number & MASK\) != 0/, allbits?: /\(number & MASK\) == MASK/, nobits?: /\(number & MASK\) == 0/ }
    asks.each do |name, ask|
      error = assert_raises(ArgumentError, name.to_s) do
        Builder.new.instance_eval do
          flags = var :flags, 5
          game_loop { halt if ask.call(flags) }
        end
      end

      assert_match(/does not answer `#{Regexp.escape(name.to_s)}`/, error.message)
      assert_match(forms.fetch(name), error.message)
    end
  end

  def test_the_and_form_the_message_names_works
    played = game_player.run(
      Builder.new.then do |builder|
        builder.instance_eval do
          flags = var :flags, 5
          hits = var :hits, 0
          game_loop { hits += 1 if (flags & 4) != 0 && (flags & 2) == 0 }
        end
        builder.finalize_program
        builder.program
      end, frames: 3
    )

    assert_equal 3, played[:hits]
  end
end
