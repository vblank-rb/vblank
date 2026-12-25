# frozen_string_literal: true

require "test_helper"

# A full screen of lines and one of five messages under them: 160 sprites are declared and 80
# shown on any pass, which is every row the Sega Genesis has in its sprite table. Each letter is
# written on its own, so that each is a sprite: the letters of one line are drawn as fewer.
class ShownTogetherOnTheGenesisGame < VBlank::Scene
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
    20.times do |at|
      column = 8 + (at * 6)
      draw_text "V", column, 32, :white
      draw_text "W", column, 40, :white
      draw_text "X", column, 48, :white
      draw_text "A", column, 8, :white if @message == :one
      draw_text "B", column, 8, :white if @message == :two
      draw_text "C", column, 8, :white if @message == :three
      draw_text "D", column, 8, :white if @message == :four
      draw_text "E", column, 8, :white if @message == :five
    end
  end
end

class TestShownTogetherOnTheGenesis < Minitest::Test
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

      assert_equal 80, interpreter.sprites.size, "message #{message + 1}"
      assert_equal interpreter.sprites, @reader.sprites, "message #{message + 1}"
      assert_equal interpreter.sprites.map { |sprite| [sprite.x, sprite.y] }.sort,
                   @reader.sprite_boxes.map { |box| [box.x, box.y] }.sort, "the table of message #{message + 1}"
    end
  end

  private def cartridge
    VBlank.build("SHOWN", console: :genesis, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      messages = scene ShownTogetherOnTheGenesisGame
      game_loop { messages.update }
    end
  end
end
