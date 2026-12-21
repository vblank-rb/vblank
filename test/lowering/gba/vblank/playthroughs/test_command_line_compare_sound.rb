# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "cli_playing"

# `vblank compare --sound`: two cartridges heard side by side from the command line, by the standard
# comparison assert_heard_alike holds them to (Playthroughs::HeardComparison). It ends 0 when they
# sound alike and 1 when they do not, saying every difference, as the comparison of pictures does.
#
# The cartridges are builds of one small game: a tune of two notes on a square voice, started on
# pass 20, then a rest as long as the rest of the tape. Settings make a second game of it that
# differs in one thing: quieter, three frames late, or its second note an E where the game plays a C.
class TestCommandLineCompareSound < Minitest::Test
  include CLIPlaying

  AGREED = 0
  DIFFERED = 1
  NOT_COMPARED = 2

  TUNE = <<~RUBY
    require "vblank"

    VBlank.game "TUNE", consoles: %i[gba] do
      loudness = setting :loudness, 15
      starts = setting :starts, 20
      wrong_note = setting :wrong_note, 0
      enable_sound
      song(:tune) do
        voice(:lead) do
          volume loudness
          note :A4, :quarter
          note(wrong_note == 1 ? :E5 : :C5, :quarter)
          8.times { rest :whole }
        end
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune if pass == starts
      end
    end
  RUBY

  # Past the end of the tune, with a moment while it plays.
  LISTEN = <<~RUBY
    VBlank.playthrough "listen" do
      wait frames: 30
      moment :tune_playing
      wait frames: 170
    end
  RUBY

  # Two builds of one game are held to the standard comparison with nothing given.
  STRICT = %w[--sound].freeze

  private def with_tunes
    Dir.mktmpdir("compare-sound") do |dir|
      File.write(File.join(dir, "tune.rb"), TUNE)
      File.write(File.join(dir, "listen.rb"), LISTEN)
      cli("build", "tune.rb", "-o", "tune.gba", dir: dir)
      cli("build", "tune.rb", "--set", "loudness=7", "-o", "quiet.gba", dir: dir)
      cli("build", "tune.rb", "--set", "starts=23", "-o", "late.gba", dir: dir)
      cli("build", "tune.rb", "--set", "wrong_note=1", "-o", "wrong.gba", dir: dir)
      yield dir
    end
  end

  def test_two_builds_that_sound_alike_end_with_nought
    with_tunes do |dir|
      out, status = cli("compare", "tune.rb", "tune.gba", "--script", "listen.rb", *STRICT, dir: dir)

      assert_equal AGREED, status.exitstatus, out
      assert_match(/The two cartridges sound alike\. 3\.\d seconds were heard\./, out)
    end
  end

  def test_a_quieter_one_ends_with_one_and_says_each_level
    with_tunes do |dir|
      out, status = cli("compare", "tune.gba", "quiet.gba", "--script", "listen.rb", *STRICT, dir: dir)

      assert_equal DIFFERED, status.exitstatus, out
      assert_match(/The two cartridges sound different\./, out)
      assert_match(/the loudness is -?[\d.]+ dB in the first/, out)
      assert_match(/Played alone, the square1 voice differs/, out)
    end
  end

  # Both cartridges are played by one emulator, so a tune three frames late is a difference by
  # default, and --max-lag-seconds says how far apart a start may be: past it the lag is the
  # difference, within it the two are lined up before they are compared.
  def test_a_late_one_is_a_difference_unless_the_start_may_be_that_far_apart
    with_tunes do |dir|
      out, status = cli("compare", "tune.gba", "late.gba", "--tape", tape(dir), *STRICT, dir: dir)
      allowed, allowed_status = cli("compare", "tune.gba", "late.gba", "--tape", tape(dir), *STRICT, "--max-lag-seconds", "0.1",
                                    "--max-lag-reason", "the late one reaches its first screen later",
                                    dir: dir)

      assert_equal DIFFERED, status.exitstatus, out
      assert_match(/the second starts 0\.0\d+ s after the first, more than the 0\.004 s they may/, out)
      assert_equal AGREED, allowed_status.exitstatus, allowed
    end
  end

  # A wrong note as loud as the right one is found by its pitch, and the voice it is on is named.
  def test_a_wrong_note_is_found_by_its_pitch
    with_tunes do |dir|
      out, status = cli("compare", "tune.gba", "wrong.gba", "--script", "listen.rb", *STRICT, dir: dir)

      assert_equal DIFFERED, status.exitstatus, out
      assert_match(/the pitch is 52\d\.\d Hz in the first and 65\d\.\d Hz in the second/, out)
      assert_match(/Played alone, the square1 voice differs/, out)
    end
  end

  # --starting-after and --snapshots start both late in the tape, as for pictures: the difference is
  # found after the start, and a snapshot of each console is kept for the next run.
  def test_starting_after_hears_from_late_in_the_tape_from_kept_snapshots
    with_tunes do |dir|
      out, status = cli("compare", "tune.gba", "quiet.gba", "--tape", tape(dir), *STRICT, "--starting-after", "tune_playing",
                        "--snapshots", "snaps", dir: dir)
      again, again_status = cli("compare", "tune.gba", "quiet.gba", "--tape", tape(dir), *STRICT, "--starting-after", "30",
                                "--snapshots", "snaps", dir: dir)

      assert_equal DIFFERED, status.exitstatus, out
      assert_operator out[/At ([\d.]+) s/, 1].to_f, :>, 0.0
      refute_empty Dir.glob(File.join(dir, "snaps", "*.state")), "a snapshot of each console"
      assert_equal DIFFERED, again_status.exitstatus, again
      assert_equal out[/At ([\d.]+) s/, 1].to_f.round(2), again[/At ([\d.]+) s/, 1].to_f.round(2)
    end
  end

  # --wav writes both sounds for a person to hear, one after the other.
  def test_wav_writes_both_sounds
    with_tunes do |dir|
      out, status = cli("compare", "tune.gba", "quiet.gba", "--script", "listen.rb", *STRICT, "--wav", "both.wav", dir: dir)

      assert_equal DIFFERED, status.exitstatus, out
      assert_match(/Wrote both sounds to both\.wav\./, out)
      assert_operator File.size(File.join(dir, "both.wav")), :>, 44
    end
  end

  # What cannot go with --sound, or is missing from it, ends with 2 and says which flag.
  def test_flags_written_wrongly_end_with_two_and_are_said_plainly
    with_tunes do |dir|
      {
        [*STRICT, "--share-may-differ", "0.5"] => /--share-may-differ.*--sound/,
        %w[--gain-db 3] => /--gain-db.*--sound/,
        [*STRICT, "--hearing", "square1"] => /--hearing needs two/,
      }.each do |wrong, says|
        out, status = cli("compare", "tune.gba", "quiet.gba", "--script", "listen.rb", *wrong, dir: dir)

        assert_equal NOT_COMPARED, status.exitstatus, "#{wrong.join(' ')}: #{out}"
        assert_match(says, out)
        refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
      end
    end
  end

  # --hearing chooses each side's voices, comma between voices and a space between the sides.
  def test_hearing_chooses_the_voices_heard_on_each_side
    with_tunes do |dir|
      out, status = cli("compare", "tune.gba", "quiet.gba", "--script", "listen.rb", *STRICT, "--hearing", "square1",
                        "square1,square2", dir: dir)

      assert_equal DIFFERED, status.exitstatus, out
      assert_match(/Heard alone: the square1 voice on the first cartridge and the square1 and square2 voices on the second/, out)
    end
  end

  # The tune's tape, recorded once from the script, for the flags a playthrough cannot take.
  private def tape(dir)
    path = File.join(dir, "listen.tape")
    cli("run", "tune.rb", "--script", "listen.rb", "--write-tape", "listen.tape", dir: dir) unless File.exist?(path)
    "listen.tape"
  end
end
