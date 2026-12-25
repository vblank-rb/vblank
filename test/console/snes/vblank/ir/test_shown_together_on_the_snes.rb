# frozen_string_literal: true

require "test_helper"

# A full screen of lines and one of five messages under them: 208 sprites are declared and 128
# shown on any pass, which is every row the Super Nintendo has in its sprite table.
class ShownTogetherOnTheSnesGame < VBlank::Scene
  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    @message = :two if @ticks == 20
    @message = :three if @ticks == 40
    @message = :four if @ticks == 60
    @message = :five if @ticks == 80
    draw_text "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVV", 8, 32, :white
    draw_text "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWW", 8, 40, :white
    draw_text "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXX", 8, 48, :white
    draw_text "YYYYYYYYYYYYYYYYYY", 8, 56, :white
    draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white if @message == :two
    draw_text "CCCCCCCCCCCCCCCCCCCC", 8, 8, :white if @message == :three
    draw_text "DDDDDDDDDDDDDDDDDDDD", 8, 8, :white if @message == :four
    draw_text "EEEEEEEEEEEEEEEEEEEE", 8, 8, :white if @message == :five
  end
end

class TestShownTogetherOnTheSnes < Minitest::Test
  Verifier = VBlank::Diagnostics::Verifier

  def teardown
    @reader&.close
  end

  def test_every_message_fills_the_sprite_table_and_no_more
    built = cartridge
    @reader = Verifier.new(built, frames: 0)
    5.times do |message|
      @reader.step(2) until @reader.passes >= 10 + (20 * message)
      interpreter = VBlank::IR::Backends::Reference.new
      interpreter.run(built.source_program, frames: @reader.passes)

      assert_equal 128, interpreter.sprites.size, "message #{message + 1}"
      # The hardware's own table, which is sent whole at a blank. The runtime's list of what it
      # placed is filled during a pass, so a read of it here can find it part filled.
      assert_equal interpreter.sprites.map { |sprite| [sprite.x, sprite.y] }.sort,
                   @reader.sprite_boxes(sizes: [[8, 8], [16, 16]]).map { |box| [box.x, box.y] }.sort, "the table of message #{message + 1}"
    end
  end

  private def cartridge
    VBlank.build("SHOWN", console: :snes, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      messages = scene ShownTogetherOnTheSnesGame
      game_loop { messages.update }
    end
  end
end
