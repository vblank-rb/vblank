# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# What a pass of an Advance game asks of its sound is handed to the sound program as the pass
# ends, so a request made early in a pass that takes several frames is heard from the blank that
# ends it, as the interpreter says (IR::SoundTimeline#plain_stamp_frame).
class TestGBASoundRequestsLatched < Minitest::Test
  # The pass whose requests are made before a loop that makes it a long one.
  SLOW_PASS = 5

  private def slow_game(turns, asks, late: false)
    chime = SoundMomentsGame.chime
    tune = SoundMomentsGame.tune
    pass_asked = SLOW_PASS
    VBlank.build("SLOWSOUND", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        if count == pass_asked
          asks == :song ? music.play(0) : sfx.play(:chime) unless late
          repeat(turns) { busy += 1 }
          asks == :song ? music.play(0) : sfx.play(:chime) if late
        end
        count = count + 1
      end
    end
  end

  # What the cartridge's sound player started on each frame, and the frame the slow pass had
  # ended by: the first one read with the pass counted.
  private def play(built)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: 0)
    reader.watch_sound_names
    began = ended = nil
    frame = 0
    until ended && frame > ended + 3
      reader.step(1)
      frame += 1
      count = reader.var(:count)
      began ||= frame if count == SLOW_PASS
      ended ||= frame if count > SLOW_PASS
      flunk "the slow pass never ended" if frame > 600
    end
    [reader.sound_names_by_frame, ended - began]
  ensure
    reader&.close
  end

  # A loop that makes the pass three frames long or more, measured here, so a quicker lowering
  # makes the loop longer and not the pass shorter.
  private def long_pass(asks, late: false)
    [2000, 4000, 8000, 16_000, 32_000, 64_000].each do |turns|
      heard, took = play(slow_game(turns, asks, late: late))
      return [heard, took] if took >= 3
    end
    flunk "no loop made a pass of three frames"
  end

  def test_an_effect_asked_early_in_a_long_pass_starts_at_the_blank_that_ends_it
    heard, took = long_pass(:effect)
    started = heard.find { |frame| frame.effects.any? }&.frame

    refute_nil started, "the effect starts"
    assert_operator started, :>=, SLOW_PASS + took, "no sooner than the blank that ends the pass"
    assert_equal interpreted_start(:effect, took), started
  end

  def test_a_song_named_early_in_a_long_pass_starts_at_the_blank_that_ends_it
    heard, took = long_pass(:song)
    started = heard.find(&:song)&.frame

    refute_nil started, "the song starts"
    assert_operator started, :>=, SLOW_PASS + took, "no sooner than the blank that ends the pass"
    assert_equal interpreted_start(:song, took), started
  end

  # A song named after the loop, in the pass's last frame, is heard from the same blank: the
  # cartridge holds a request until its pass ends wherever in the pass it was made, as the
  # interpreter stamps it.
  def test_a_song_named_late_in_a_long_pass_starts_at_the_blank_that_ends_it
    heard, took = long_pass(:song, late: true)
    started = heard.find(&:song)&.frame

    refute_nil started, "the song starts"
    assert_operator started, :>=, SLOW_PASS + took, "no sooner than the blank that ends the pass"
    assert_equal interpreted_start(:song, took), started
  end

  # More requests in one pass than the list holds: the one asked for last is still heard.
  def test_a_pass_that_asks_more_than_the_list_holds_loses_nothing
    chime = SoundMomentsGame.chime
    tune = SoundMomentsGame.tune
    built = VBlank.build("FULLLIST", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        if count == SLOW_PASS
          repeat(100) { stop_music }
          music.play(0)
          sfx.play(:chime)
        end
        count = count + 1
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(built, frames: SLOW_PASS + 20)
    reader.watch_sound_names
    heard = reader.sound_names_by_frame

    assert heard.any? { |frame| frame.effects.any? }, "the effect asked for after the list filled starts"
    assert heard.last.song, "and so does the song"
  ensure
    reader&.close
  end

  # The frame the interpreter starts it on, its sixth pass as many frames long: the one after the
  # blank it starts at, which is how a cartridge's frames are numbered.
  private def interpreted_start(asks, took)
    player = VBlank::IR::Backends::Reference.new
    player.frames_each_pass { |pass| pass == SLOW_PASS ? took : 1 }
    player.run(slow_game(1, asks).source_program, frames: SLOW_PASS + 10)
    kind = asks == :song ? :note : :sound_effect
    first = player.timed_audio.find { |timed| timed.entry[0] == kind }
    first && ((first.moment / VBlank::Console::ADVANCE.cycles_a_frame).floor + 1)
  end
end
