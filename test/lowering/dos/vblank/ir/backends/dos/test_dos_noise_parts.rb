# frozen_string_literal: true

require "test_helper"

# A song's NOISE PART on DOS: its drum hits are the Sound Blaster's hiss (Runtime::Samples), struck by the song table
# (DOS::Music) beside the AdLib's notes. DOS::CheckedRun holds the sound log to the interpreter's pass for pass, and
# these tests LISTEN, as test_dos_recordings.rb does: a log can share a mistake with the table that wrote it.
class TestDOSNoiseParts < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  private def loudest(run, range) = run.loudest_each_frame[range].max

  # A song of one drum part, hits one beat apart (a beat is a quarter of a second at 240 beats a minute), and
  # whatever else +extra+ adds to the game.
  private def drums_only(decay: :fast, volume: 15, hits: 4, rests: 0, &extra)
    program_of do
      screen :bitmap
      enable_sound
      song :beat do
        tempo 240
        voice :drums, plays: :noise do |v|
          v.volume volume
          v.decay decay
          hits.times { v.note :C4, :quarter }
          # ...and a long rest, so the song comes round after the frames each test reads
          rests.times { v.rest :quarter }
        end
      end
      instance_exec(&extra) if extra
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :beat if pass == 3
      end
    end
  end

  def test_a_drum_hit_is_heard_as_noise_and_dies_away
    run = played(drums_only(hits: 1, rests: 12), 80)

    assert_operator loudest(run, 5..12), :>, 1000, "heard as the hit sounds"
    assert_operator loudest(run, 60..79), :<, 50, "a fast hit has faded away"
  end

  def test_each_hit_of_the_part_is_heard
    run = played(drums_only(decay: :fast, hits: 4), 90)
    hits = run.loudest_each_frame.each_cons(2).count { |before, now| now > 1000 && before < now / 2 }

    assert_operator hits, :>=, 3, "a hit for each beat"
  end

  def test_a_part_that_never_fades_goes_on_until_the_song_stops
    program = drums_only(decay: :none, hits: 8) do
      pass = var :stopper, 0
      each_pass { pass += 1 }
    end
    run = played(program, 40)

    assert_operator loudest(run, 30..39), :>, 1000
  end

  def test_a_stopped_song_silences_its_drums
    program = program_of do
      screen :bitmap
      enable_sound
      song :beat do
        tempo 240
        voice :drums, plays: :noise do |v|
          v.volume 15
          v.decay :none
          8.times { v.note :C4, :quarter }
        end
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :beat if pass == 3
        stop_music if pass == 30
      end
    end
    run = played(program, 70)

    assert_operator loudest(run, 10..28), :>, 1000
    assert_operator loudest(run, 45..69), :<, 50, "silent after stop_music"
  end

  def test_a_quieter_part_is_quieter
    loud = loudest(played(drums_only(decay: :none, volume: 15, hits: 4), 30), 8..28)
    soft = loudest(played(drums_only(decay: :none, volume: 7, hits: 4), 30), 8..28)

    assert_in_delta loud * 7 / 15.0, soft, loud * 0.12
  end

  # A note that swells climbs from its own volume to full: a swelling hit is quieter at its start than at its end.
  def test_a_swelling_hit_gets_louder
    program = program_of do
      screen :bitmap
      enable_sound
      song :rise do
        tempo 60
        voice :drums, plays: :noise do |v|
          v.volume 15
          v.note :C6, :whole, swell: 1, volume: 1
        end
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :rise if pass == 3
      end
    end
    run = played(program, 90)

    assert_operator loudest(run, 60..80), :>, loudest(run, 6..10) * 2, "louder as it swells"
  end

  # The music volume lowers a drum part with the rest of the music.
  def test_the_music_volume_lowers_a_drum_part
    program = lambda do |level|
      program_of do
        screen :bitmap
        enable_sound
        song :beat do
          tempo 240
          voice :drums, plays: :noise do |v|
            v.volume 15
            v.decay :none
            8.times { v.note :C4, :quarter }
          end
        end
        pass = var :pass, 0
        game_loop do
          pass += 1
          music_volume level
          play_song :beat if pass == 3
        end
      end
    end
    full = loudest(played(program.call(100), 30), 8..28)
    half = loudest(played(program.call(50), 30), 8..28)

    assert_operator full, :>, 1000
    assert_in_delta full / 2.0, half, full * 0.15
  end

  # A hit plays at ITS NOTE's volume and fade, and at its part's only where the note says none (rg_music.c, PART_NOISE:
  # sounded is the note's volume, fade is note_fade).
  private def notes_of_a_part(part_volume:, part_decay:, **note)
    program_of do
      screen :bitmap
      enable_sound
      song :beat do
        tempo 240
        voice :drums, plays: :noise do |v|
          v.volume part_volume
          v.decay part_decay
          8.times { v.note :C4, :quarter, **note }
        end
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :beat if pass == 3
      end
    end
  end

  def test_a_note_quieter_than_its_part_is_quieter
    loud = loudest(played(notes_of_a_part(part_volume: 15, part_decay: :none), 30), 8..28)
    soft = loudest(played(notes_of_a_part(part_volume: 15, part_decay: :none, volume: 3), 30), 8..28)

    assert_in_delta loud * 3 / 15.0, soft, loud * 0.1
  end

  def test_a_note_that_fades_faster_than_its_part_fades_away
    held = played(notes_of_a_part(part_volume: 15, part_decay: :none), 40)
    fading = played(notes_of_a_part(part_volume: 15, part_decay: :none, decay: :fast), 40)

    assert_operator held.loudest_each_frame[12..38].min, :>, 1000, "a part that never fades does not dip"
    assert_operator fading.loudest_each_frame[12..38].min, :<, 4000, "each hit has all but faded away before the next beat (a step of volume is 1792)"
  end

  # A drum beside AdLib parts, in a song that comes round again: the log is held to the interpreter's and the hiss is
  # heard both times round.
  def test_a_drum_beside_adlib_parts_sounds_each_time_the_song_comes_round
    program = program_of do
      screen :bitmap
      enable_sound
      song :band do
        tempo 240
        voice(:lead) { |v| 4.times { v.note :C5, :quarter } }
        voice(:bass) { |v| 4.times { v.note :C3, :quarter } }
        voice :drums, plays: :noise do |v|
          v.volume 15
          v.decay :fast
          4.times { v.note :C4, :quarter }
        end
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band if pass == 3
      end
    end
    run = played(program, 150) # a round is a second, 70 frames

    assert_operator loudest(run, 8..20), :>, 1000, "heard the first time round"
    assert_operator loudest(run, 80..95), :>, 1000, "heard again as the song comes round"
    assert_operator run.audio.count { |entry| entry.first == :noise }, :>=, 8
  end
end
