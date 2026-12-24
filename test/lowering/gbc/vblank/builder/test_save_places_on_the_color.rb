# frozen_string_literal: true

require "test_helper"

# The table of places on the Color, which keeps its rows in save memory and not in work memory
# (Builder::SavePlaces): a record that grows or comes in another order is found where its saves are, and
# the cartridge's save memory ends up the interpreter's byte for byte (CheckedRun compares them).
class TestSavePlacesOnTheColor < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # Each build keeps :settings and :file. A saves 42 and 43 into files 0 and 1 and 7 into the settings.
  private def version(copies: 2, order: %i[settings file])
    VBlank.game("PLACES", consoles: %i[gba gbc]) do
      speed = 1
      hearts = 3
      records = order.to_h do |name|
        record = if name == :settings
                   save_data(:settings) { keep speed }
                 else
                   save_data(:file, copies: copies) { keep hearts }
                 end
        [name, record]
      end
      shown0 = -1
      shown1 = -1
      kept_speed = -1
      game_loop do
        if pressed(:a)
          hearts = 42
          records[:file][0].save
          hearts = 43
          records[:file][1].save
          speed = 7
          records[:settings][0].save
        end
        shown0 = records[:file][0].peek(hearts)
        shown1 = records[:file][1].peek(hearts)
        kept_speed = records[:settings][0].peek(speed)
      end
    end
  end

  private def play(game, store, frames: 4, pressing: nil)
    run = GBC::CheckedRun.new(save: store)
    run = run.input_each_frame { |frame| frame == 6 ? Array(pressing) : [] } if pressing
    run.run(game.program(console: :gbc), frames: frames)
  end

  private def saved_by_the_first_build
    SaveImage.new.tap { |store| play(version, store, frames: 40, pressing: :a) }
  end

  def test_a_record_given_more_copies_keeps_the_saves_it_had
    run = play(version(copies: 4), saved_by_the_first_build, frames: 8)

    assert_equal [42, 43, 7], [run[:shown0], run[:shown1], run[:kept_speed]]
  end

  def test_records_declared_in_another_order_keep_their_saves
    run = play(version(order: %i[file settings]), saved_by_the_first_build, frames: 8)

    assert_equal [42, 43, 7], [run[:shown0], run[:shown1], run[:kept_speed]]
  end

  def test_a_game_started_again_on_the_same_save_keeps_it
    store = saved_by_the_first_build
    play(version, store, frames: 8)
    run = play(version, store, frames: 8)

    assert_equal [42, 43, 7], [run[:shown0], run[:shown1], run[:kept_speed]]
  end
end
