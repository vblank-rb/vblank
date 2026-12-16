# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ps1_pass_work"

# The PlayStation's sound program runs from the vertical blank's interrupt, so it keeps real time
# whatever the game is doing: a pass that takes thirty frames hears its song note by note, as it
# plays. Each game is played in Beetle PSX, and the program's own count of the sounds it has made
# is read after every frame the emulator shows.
class TestPS1SoundOnTheBlank < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # A pass this many lines past the blank it began before takes this many frames.
  PASS_FRAMES = 30
  PASS_ENDS = (((PASS_FRAMES - 2) * PS1PassWork::FRAME_LINES) + 60)..(((PASS_FRAMES - 2) * PS1PassWork::FRAME_LINES) + 200)

  # A note starts every this many frames of the song below.
  NOTE_FRAMES = 8

  # Frames played before the sounds are counted, so setting up and the first pass are over, and
  # frames counted: several passes' worth.
  SETTLING_FRAMES = 100
  COUNTED_FRAMES = 150

  def test_a_song_plays_on_through_a_pass_that_takes_thirty_frames
    turns = PS1PassWork.turns_ending_within(PASS_ENDS)
    frames = frames_with_sounds(song_game(turns))

    gaps = frames.each_cons(2).map { |before, after| after - before }
    assert_operator frames.size, :>=, COUNTED_FRAMES / NOTE_FRAMES - 2, "a note every #{NOTE_FRAMES} frames"
    assert_operator gaps.max, :<=, NOTE_FRAMES + 1, "no wait for the pass to end: #{frames.inspect}"
  end

  private

  def song_game(turns)
    VBlank.game("SLOW SONG", consoles: %i[ps1]) do
      enable_sound
      song(:tune) do
        tempo 450
        voice(:lead) do
          16.times do |i|
            note %i[C4 D4 E4 G4][i % 4], :quarter
          end
        end
      end
      play_song :tune
      total = 0
      func(:work) { repeat(turns) { total += 3 } }
      game_loop { call :work }
    end
  end

  # The emulator frames, among those counted, on which the program's sound log grew.
  def frames_with_sounds(game)
    exe = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    logged_at = exe.built.runtime.fetch(PS1::Runtime::Sound::LOGGED)
    path = File.join(Dir.mktmpdir("ps1-sound-on-the-blank"), "game.exe")
    exe.write(path)
    core = RubyPS1Emulator::Core.new(path)
    SETTLING_FRAMES.times { core.run_frame }
    before = core.ram_read32(logged_at)
    COUNTED_FRAMES.times.filter_map do |frame|
      core.run_frame
      now = core.ram_read32(logged_at)
      grew = now != before
      before = now
      frame if grew
    end
  ensure
    core&.destroy
  end
end
