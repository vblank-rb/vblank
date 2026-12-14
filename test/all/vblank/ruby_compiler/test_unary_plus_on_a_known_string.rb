# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Sound data read out of a file a chunk at a time, as a game reader gathers it while building.
class ChunkReader
  def initialize(data) = @data = data

  # Chunks of the file from +from+ on, joined until they hold +length+ bytes.
  def gather(from, length)
    bytes = +"".b
    at = from
    while bytes.bytesize < length && at < 4
      bytes << chunk(at)
      at += 1
    end
    bytes[0, length]
  end

  private def chunk(index) = @data[index * 3, 3]
end

# A scene that gathers its sound as it is set up, and draws a square if it got all it asked for.
class GatheringScene < VBlank::Scene
  def initialize
    @size = ChunkReader.new("abcdefghijkl".b).gather(1, 5).size
  end

  def update
    fill_rect 0, 0, 4, 4, :white if @size == 5
  end
end

# `+""` is a String that can change; `-""` is one that cannot.
class TestUnaryPlusOnAKnownString < Minitest::Test
  include RubyAnswers

  def test_a_binary_string_gathered_from_chunks_while_a_scene_is_set_up
    built = VBlank.game("GATHER", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      gathering = scene GatheringScene
      game_loop do
        clear_screen :black
        gathering.update
      end
    end
    player = game_player
    player.run(built.program(console: game_console), frames: 3)

    assert_equal VBlank::Graphics::Color.resolve(:white), player.screen.pixel(1, 1)
  end

  def test_unary_plus_and_minus_of_a_known_string
    agrees("unary plus", reads: %i[size], passes: 2) do
      size = 0
      game_loop { size = (+"ab").size + (-"cde").size }
    end
  end
end
