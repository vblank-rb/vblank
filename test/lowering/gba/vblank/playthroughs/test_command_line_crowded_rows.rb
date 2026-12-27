# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "cli_playing"

# `vblank run` with a script or a tape tells of a row with more sprites than the console draws, in
# the words a person playing is told, once for each crowd, and ends as it would without one. The
# Replay line of a test's play that failed for such a row is this command.
class TestCommandLineCrowdedRows < Minitest::Test
  include CLIPlaying

  # Eleven sprites on row 40 once A is pressed, one more than a Game Boy Color draws. They move
  # each pass, so the crowd stays and the picture does not.
  CROWD = <<~RUBY
    require "vblank"

    VBlank.game "CROWD", consoles: %i[gba gbc] do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\\n") }
      image(:other, "#" => :blue) { Array.new(8) { "########" }.join("\\n") }
      men = (0...11).map { |i| sprite :"man\#{i}", image: i.even? ? :man : :other, at: [i * 7, 40] }
      last = men.last
      last.hide
      game_loop do
        last.show if pressed(:a)
        men.each { |man| man.x += 1 }
      end
    end
  RUBY

  # The crowd shows at frame 4 and stays.
  STAYS = <<~RUBY
    VBlank.playthrough "crowd" do
      wait frames: 3
      press :a
      wait frames: 8
    end
  RUBY

  # The script ends on the frame that shows the crowd, as the tape of a failed play does.
  ENDS_ON_IT = <<~RUBY
    VBlank.playthrough "crowd" do
      wait frames: 3
      hold :a, frames: 1
    end
  RUBY

  WARNING = /^warning: Row 40 of the screen holds 11 sprite pieces\. A Game Boy Color draws 10 /

  # Twelve things of one Array on one spot of row 40, where none that is left out is seen to be
  # missing, which spread along the row at the tenth pass.
  GAP = <<~RUBY
    require "vblank"

    Walker = Struct.new(:x, :y) do
      drawn_as :man
    end

    VBlank.game "GAP", consoles: %i[gbc] do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\\n") }
      walkers = Array.new(capacity: 12)
      12.times { walkers << Walker.new(10, 40) }
      passes = 0
      game_loop do
        passes += 1
        walkers.each_with_index { |one, i| one.x = 10 + i * 10 } if passes == 10
      end
    end
  RUBY

  # Eleven things of one Array on row 40, and a twelfth that joins them at the tenth pass.
  JOINED = <<~RUBY
    require "vblank"

    Walker = Struct.new(:x, :y) do
      drawn_as :man
    end

    VBlank.game "JOINED", consoles: %i[gbc] do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\\n") }
      walkers = Array.new(capacity: 12)
      12.times { |i| walkers << Walker.new(10 + i * 10, i < 11 ? 40 : 100) }
      passes = 0
      game_loop do
        passes += 1
        walkers.each { |one| one.y = 40 } if passes == 10
      end
    end
  RUBY

  def test_a_script_tells_of_a_crowded_row_once
    with_crowd(STAYS) do |dir|
      out = played("--script", "crowd.rb", "--console", "gbc", dir: dir)

      assert_equal 1, out.scan(WARNING).size, out
      assert_match(/`allow_crowded_rows: true` to `screen :tiled`/, out)
      assert_match(/Played 13 frames/, out)
    end
  end

  def test_the_tape_that_ends_on_the_crowded_frame_tells_of_it
    with_crowd(ENDS_ON_IT) do |dir|
      played("--script", "crowd.rb", "--console", "gbc", "--write-tape", "crowd.tape", dir: dir)
      out = played("--tape", "crowd.tape", "--console", "gbc", dir: dir)

      assert_equal 1, out.scan(WARNING).size, out
      assert_match(/Played 4 frames/, out)
    end
  end

  def test_a_play_on_the_interpreter_tells_of_it_once
    with_crowd(STAYS) do |dir|
      out = played("--script", "crowd.rb", "--console", "gbc", "--on", "interpreter", dir: dir)

      assert_equal 1, out.scan(WARNING).size, out
    end
  end

  def test_a_play_in_a_window_tells_of_it_once
    with_crowd(STAYS) do |dir|
      drivers = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy" }
      out, status = Open3.capture2e(drivers, RUBY, BIN, "run", "game.rb", "--script", "crowd.rb", "--console", "gbc",
                                    "--window", "--settings-file", File.join(dir, "settings.txt"), chdir: dir)
      flunk out.lines.first.chomp if out.include?("cannot find SDL3")

      assert status.success?, out
      assert_equal 1, out.scan(WARNING).size, out
    end
  end

  # The Game Boy Advance, the first console the game names, counts no sprites on a row.
  def test_the_console_that_draws_the_row_is_told_nothing
    with_crowd(STAYS) do |dir|
      out = played("--script", "crowd.rb", dir: dir)

      refute_match(/warning:/, out)
    end
  end

  # A crowd that first loses nothing seen is looked over again on each pass: a tape ends on the
  # frame that shows the loss, so nothing later can tell of it.
  def test_a_tape_tells_of_a_crowd_that_was_harmless_at_first
    with_crowd(waits(10), game: GAP) do |dir|
      played("--script", "crowd.rb", "--write-tape", "crowd.tape", dir: dir)
      out = played("--tape", "crowd.tape", dir: dir)

      assert_equal 1, out.scan(/^warning: Row 40 of the screen holds 12 /).size, out
      assert_match(/Played 10 frames/, out)
    end
  end

  def test_a_script_tells_of_a_crowd_that_was_harmless_at_first
    with_crowd(waits(25), game: GAP) do |dir|
      out = played("--script", "crowd.rb", dir: dir)

      assert_equal 1, out.scan(/^warning: /).size, out
    end
  end

  def test_a_fuller_row_of_the_same_sprites_is_told_too
    with_crowd(waits(25), game: JOINED) do |dir|
      [[], ["--on", "interpreter"]].each do |way|
        out = played("--script", "crowd.rb", *way, dir: dir)

        assert_equal %w[11 12], out.scan(/^warning: Row 40 of the screen holds (\d+) /).flatten, out
      end
    end
  end

  private def waits(frames) = "VBlank.playthrough \"crowd\" do\n  wait frames: #{frames}\nend\n"

  private def with_crowd(script, game: CROWD)
    Dir.mktmpdir("cli") do |dir|
      File.write(File.join(dir, "game.rb"), game)
      File.write(File.join(dir, "crowd.rb"), script)
      yield dir
    end
  end

  private def played(*presses, dir:)
    out, status = cli("run", "game.rb", *presses, dir: dir)
    assert status.success?, out
    out
  end
end
