# frozen_string_literal: true

require "compiled_program"

# The rows a crowd of sprites loses, held to the picture: the rows the interpreter says lose drawn
# pixels (Reference#crowded_rows), and the sprites it names on them, against the rows where the
# console's picture does not have a sprite's pixel. On the console's own lowering run the picture
# is the cartridge's, in its emulator.
module CrowdedRowChecks
  include CompiledProgram

  RED = VBlank::Graphics::Color.resolve(:red)
  GREEN = VBlank::Graphics::Color.resolve(:green)
  BLUE = VBlank::Graphics::Color.resolve(:blue)

  # A sprite's picture on the screen: its name in the game, its lit rows ("#"), its top left and
  # its colour. No two of one game's may share a lit pixel.
  Shown = Data.define(:name, :art, :x, :y, :color)

  private def crowd_game(console, &block)
    compiled_program(options: VBlank::Cartridge::Options.new(console: console), &block)
  end

  # A picture +wide+ by +tall+ lit all over, as rows of "#".
  def lit(wide, tall) = Array.new(tall, "#" * wide)

  # The interpreter's crowded rows of +game+ after a few frames, held to the picture +placed+
  # (Shown) shows: a row loses drawn pixels there exactly where the picture lacks one, and the
  # sprites named are those lacking.
  private def assert_crowded_rows_match_picture(game, placed)
    screen = game_player.run(game, frames: 3).screen
    crowded = VBlank::IR::Backends::Reference.new.run(game, frames: 3).crowded_rows
    said = crowded.reject { |row| row.losing.empty? }.to_h { |row| [row.line, row.losing.sort] }

    assert_equal lost_rows(screen, game.described_console, placed), said
    crowded
  end

  private def lost_rows(screen, console, placed)
    lost = Hash.new { |all, line| all[line] = [] }
    placed.each do |shown|
      shown.art.each_with_index do |row, down|
        row.each_char.with_index do |dot, across|
          x = shown.x + across
          y = shown.y + down
          next unless dot == "#" && x >= 0 && x < console.screen_width && y >= 0 && y < console.screen_height

          lost[y] << shown.name unless screen.pixel(x, y) == shown.color
        end
      end
    end
    lost.keys.sort.to_h { |line| [line, lost[line].uniq.sort] }
  end
end
