# frozen_string_literal: true

require "test_helper"
require "first_pass_presses"

# The power cut off while the Color's table of places is rewritten (Builder::SavePlaces keeps its rows in
# save memory there): a record that grows is moved, and the next power-on finds both files at every cut,
# one for each byte the move writes.
class TestSavePlacesOnTheColorInterpreter < Minitest::Test
  include FirstPassPresses

  Reference = VBlank::IR::Backends::Reference

  # A save image that counts the bytes written to it since it was copied, which is the step a cut counts in
  # (SaveImage#cut_power_after).
  class CountingSaveImage < SaveImage
    def initialize_copy(source)
      super
      @bytes_written = 0
    end

    def bytes_written = @bytes_written ||= 0

    private

    def spend_power!
      super
      @bytes_written = bytes_written + 1
    end
  end

  private def version(copies:)
    VBlank.game("MOVES", consoles: %i[gba gbc]) do
      speed = 1
      hearts = 3
      # The file record comes first, so the settings sit right after its copies and a record with more
      # copies has no room to grow where it is and moves.
      files = save_data(:file, copies: copies) { keep hearts }
      settings = save_data(:settings) { keep speed }
      shown0 = -1
      shown1 = -1
      kept_speed = -1
      game_loop do
        if pressed(:a)
          hearts = 42
          files[0].save
          hearts = 43
          files[1].save
          speed = 7
          settings[0].save
        end
        shown0 = files[0].peek(hearts)
        shown1 = files[1].peek(hearts)
        kept_speed = settings[0].peek(speed)
      end
    end
  end

  private def play(store, copies:, pressing: {}, frames: 4)
    Reference.new(save: store).input_each_frame(&presses_from_first_pass(pressing))
             .run(program(copies: copies), frames: frames)
  end

  # Built once: the test below plays it twice for every byte the move writes.
  private def program(copies:)
    @programs ||= {}
    @programs[copies] ||= version(copies: copies).program(console: :gbc)
  end

  private def rows_by_key(store) = store.table.to_h { |row| [row.key, row.at] }

  def test_moving_a_record_cut_off_at_any_byte_written_loses_nothing
    before = CountingSaveImage.new
    play(before, copies: 2, pressing: { 2 => :a }, frames: 12)

    whole = before.dup
    play(whole, copies: 4)
    moved = rows_by_key(whole).select { |key, at| rows_by_key(before)[key] && rows_by_key(before)[key] != at }

    refute_empty moved, "growing the file record did not move it, so the cuts below prove nothing"
    assert_operator whole.bytes_written, :>, 100, "the move was only #{whole.bytes_written} bytes written"

    (0...whole.bytes_written).each do |cut|
      store = before.dup
      play(store.cut_power_after(cut), copies: 4)

      assert_equal cut, store.bytes_written, "the power was not cut after byte #{cut} of the move"
      back = play(store, copies: 4)

      assert_equal [42, 43, 7], [back[:shown0], back[:shown1], back[:kept_speed]], "cut after #{cut} bytes"
    end
  end
end
