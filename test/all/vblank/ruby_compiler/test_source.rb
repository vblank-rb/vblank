# frozen_string_literal: true

require "test_helper"

# Where the compiler reads a game's code: the file Ruby says it was written in, read again when it
# changed since the last build read it.
class TestSource < Minitest::Test
  def test_a_file_changed_between_builds_is_read_again
    Dir.mktmpdir("reloaded") do |folder|
      path = File.join(folder, "reloaded.rb")

      assert_equal shown(:red), corner_after_writing(path, :red, Time.at(1_000_000))
      assert_equal shown(:blue), corner_after_writing(path, :blue, Time.at(2_000_000))
    end
  end

  private

  # The top left pixel of the game written to +path+, painting +color+ every pass, its file marked
  # changed at +time+, built and played a pass, as `vblank run` builds a game it loaded again.
  def corner_after_writing(path, color, time)
    written = "proc { screen :bitmap; game_loop { fill_rect 0, 0, 4, 4, :#{color} } }"
    File.write(path, written)
    File.utime(time, time, path)
    block = eval(written, binding, path, 1) # rubocop:disable Security/Eval -- the game this test wrote
    game = VBlank.game("RELOADED", consoles: %i[gba gbc snes genesis ps1], plain_ruby: :compiled, &block)
    game_player.run(game.program(console: game_console), frames: 1).screen.pixel(1, 1)
  end
end
