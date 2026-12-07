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

  # A build started inside another, as a game's setup can build a second game, is part of the outer
  # one: it keeps what the outer build learnt of the file, and leaves it to the outer build to forget.
  def test_a_build_inside_a_build_keeps_the_outer_build_s_answers
    source = VBlank::RubyCompiler::Source
    file = __FILE__
    asked = 0
    trace = TracePoint.new(:c_call) { |point| asked += 1 if point.method_id == :mtime && point.self == File }
    trace.enable(target_thread: Thread.current) do
      source.checking_files_once do
        source.changed_at(file)
        source.checking_files_once { source.changed_at(file) }
        source.changed_at(file)
      end
    end

    assert_equal 1, asked
  end

  private

  # The top left pixel of the game written to +path+, painting +color+ every pass, its file marked
  # changed at +time+, built and played a pass, as `vblank run` builds a game it loaded again.
  def corner_after_writing(path, color, time)
    written = "proc { screen :bitmap; game_loop { fill_rect 0, 0, 4, 4, :#{color} } }"
    File.write(path, written)
    File.utime(time, time, path)
    block = eval(written, binding, path, 1) # rubocop:disable Security/Eval -- the game this test wrote
    game = VBlank.game("RELOADED", consoles: %i[gba gbc snes genesis ps1 dos], plain_ruby: :compiled, &block)
    game_player.run(game.program(console: game_console), frames: 1).screen.pixel(1, 1)
  end
end
