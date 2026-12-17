# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "heard_film"

# A film of a DOS program carries its sound: the AdLib's beep, mixed by DOSBox and read back by
# DOSProbe, is on the film's frames that show it. Played end to end, program to MP4, and decoded
# again with ffmpeg.
class TestDOSFilmBeep < Minitest::Test
  # A film plays each side in a copy of this process (Diagnostics::Film#start_side_process forks),
  # and only the main Ractor may fork.
  runs_on_the_main_ractor!
  include HeardFilm

  DOS = VBlank::IR::Backends::DOS
  BEEP_PASS = 20

  private def beeping
    VBlank.game("DOSFILM", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep 440, volume: 15, decay: :none if pass == 20
        clear_screen :blue if pass < 20
        clear_screen :red if pass >= 20
      end
    end.program(console: :dos)
  end

  def test_a_dos_film_hears_the_beep_on_the_frames_that_show_it
    exe = DOS.new.build(beeping)
    Dir.mktmpdir("dos-film-sound") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Playthroughs::Probe.open(path)
      film = File.join(dir, "dos.mp4")
      VBlank::Diagnostics::Film.make(film, sides: { "dos" => -> { probe } }, parts: [1..60], sound: "dos")
      left, right = film_sound(film)

      assert_equal 1, audio_streams(film).size
      assert_operator left.max, :>, 0, "the film has sound"
      assert_equal left, right, "the AdLib is one speaker, heard in both"
      assert_operator onset(left), :>=, BEEP_PASS - 6, "the beep is not before the pass that sounds it"
      assert_operator onset(left), :<=, BEEP_PASS + 6, "and is on the frames that show it"
    ensure
      probe&.close
    end
  end
end
