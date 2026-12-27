# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A sound made with `fm:` played by name, as the Genesis plays it: on a voice of its FM chip. The
# Genesis's own run holds the chip's registers to the sound log after every pass; the runs that
# build the game as C, JavaScript or Ruby have no chip, and say only what the interpreter logs.
class TestChipSoundPlaysOnTheGenesis < Minitest::Test
  Sounds = VBlank::Audio::TwoOperatorSound
  FIRST = VBlank::IR::Tunes::FM_CHANNEL

  def test_a_chord_takes_a_voice_a_note_and_loads_each_once
    log = log_of(frames: 40) do
      keys = instrument :keys, fm: :electric_piano
      pass = 0
      game_loop do
        pass += 1
        keys.play(:C4, :E4, :G4) if pass == 2
        keys.play(:C4, :E4, :G4) if pass == 20
      end
    end

    assert_equal [FIRST, FIRST + 1, FIRST + 2, FIRST + 3, FIRST + 4, FIRST + 5], voices_struck(log)
    assert_equal 6, log.count { |kind,| kind == :instrument }
    assert_equal [262, 330, 392] * 2, notes_struck(log)
    refute log.any? { |kind,| kind == :sample }
  end

  def test_once_every_voice_is_in_use_a_play_cuts_off_the_oldest
    log = log_of(frames: 40) do
      bell = instrument :bell, fm: :bell
      notes = [:C5, :D5, :E5, :F5, :G5, :A5, :B5]
      pass = 0
      game_loop do
        pass += 1
        notes.each_with_index { |note, at| bell.play(note) if pass == 2 + (at * 3) }
      end
    end

    assert_equal [*(FIRST...(FIRST + 6)), FIRST], voices_struck(log)
  end

  def test_a_song_using_every_voice_lends_one_and_takes_it_back
    log = log_of(frames: 200) do
      keys = instrument :keys, fm: :electric_piano
      bell = instrument :bell, fm: :bell
      song :tune do
        tempo 150
        6.times do |number|
          voice :"part#{number}", plays: :keys do
            20.times { note :C4, :eighth }
          end
        end
      end
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if pass == 20
      end
    end

    struck = log.each_with_index.select { |(kind, _, _, hz), _| kind == :voice && hz.positive? }
    assert_equal (FIRST...(FIRST + 6)).to_a, struck.map { |(_, channel), _| channel }.uniq.sort

    bell_at = struck.find { |(_, _, who), _| who == :bell }.last
    last = FIRST + 5
    assert_equal last, log[bell_at][1]
    loads = log.each_index.select { |at| log[at][0] == :instrument && log[at][1] == last && at > bell_at }
    returned_at = loads.first
    refute_nil returned_at, "the song's instrument is loaded back into the lent voice"
    assert_equal log.find { |kind, channel,| kind == :instrument && channel == last }[2], log[returned_at][2]

    meanwhile = log[(bell_at + 1)...returned_at]
    refute meanwhile.any? { |kind, channel, who| kind == :voice && channel == last && who == :tune }, "the part is silent while the voice is lent"
    assert meanwhile.any? { |kind, channel, who| kind == :voice && channel == FIRST && who == :tune }, "the other parts play on"
    assert log.drop(returned_at).any? { |kind, channel, who| kind == :voice && channel == last && who == :tune }, "the part comes back"
  end

  def test_a_stopped_play_gives_the_voice_back_once_it_has_died_away
    log = log_of(frames: 100) do
      keys = instrument :keys, fm: :electric_piano
      organ = instrument :organ, fm: :organ
      TestChipSoundPlaysOnTheGenesis.six_part_song(self, keys)
      pass = 0
      game_loop do
        pass += 1
        organ.play(:C4) if pass == 20
        organ.stop if pass == 23
      end
    end

    last = FIRST + 5
    stopped = log.index { |kind, channel, who, hz| kind == :voice && channel == last && who == :organ && hz.zero? }
    returned = log.each_index.find { |at| at > stopped && log[at][0] == :instrument && log[at][1] == last }
    refute_nil returned, "the voice goes back"
    assert_operator log[stopped...returned].count { |kind, channel, who| kind == :voice && who == :tune && channel == FIRST }, :<=, 1
  end

  # What the song plays while its voice is lent changes what goes back into it, under the
  # music volume too, and stopping the tune leaves the play sounding.
  def test_the_voice_gets_the_song_instrument_of_now_under_a_volume_and_a_stop
    log = log_of(frames: 300) do
      keys = instrument :keys, fm: :electric_piano
      instrument :low, fm: :bass
      bell = instrument :bell, fm: :bell
      TestChipSoundPlaysOnTheGenesis.six_part_song(self, keys, changing_to: :low)
      volume = 100
      pass = 0
      game_loop do
        pass += 1
        music_volume volume
        bell.play(:C5) if pass == 60
        volume = 60 if pass == 70
        bell.play(:E5) if pass == 170
        stop_music if pass == 200
      end
    end

    last = FIRST + 5
    loads = log.each_index.select { |at| log[at][0] == :instrument && log[at][1] == last }
    bass = Sounds::BUILT_IN[:bass].fm_instrument
    piano = Sounds::BUILT_IN[:electric_piano].fm_instrument
    names = loads.map { |at| { piano => :keys, bass => :low }.fetch(log[at][2], :bell) }
    assert_equal %i[keys bell low bell], names
  end

  # The play is over once its voice has gone back, so a stop after that cuts nothing of the tune.
  def test_a_stop_after_the_voice_has_gone_back_leaves_the_tune_alone
    log = log_of(frames: 230) do
      keys = instrument :keys, fm: :electric_piano
      bell = instrument :bell, fm: :bell
      TestChipSoundPlaysOnTheGenesis.six_part_song(self, keys)
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if pass == 20
        bell.stop if pass == 200
      end
    end

    assert_empty key_offs_by(log, :bell)
  end

  # ...and one whose song had not started when the voice went back, which held no instrument to
  # load into it. Asserted against what must be: the tune's note goes on.
  def test_a_stop_after_the_play_leaves_a_song_started_since_alone
    log = log_of(frames: 250) do
      keys = instrument :keys, fm: :electric_piano
      bell = instrument :bell, fm: :bell
      song :tune do
        tempo 150
        6.times { |number| voice(:"part#{number}", plays: keys) { 20.times { note :C4, :eighth } } }
      end
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if pass == 3
        play_song :tune if pass == 180
        bell.stop if pass == 230
      end
    end

    started = log.index { |kind, channel, who| kind == :voice && channel == FIRST + 5 && who == :tune }
    assert_empty key_offs_by(log.drop(started), :bell)
  end

  private def key_offs_by(log, who) = log.select { |kind, _, by, hz| kind == :voice && by == who && hz.zero? }

  def test_the_volume_is_the_play_volume
    log = log_of(frames: 10) do
      bell = instrument :bell, fm: :bell
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5, volume: :half) if pass == 2
      end
    end

    assert_equal [8], log.filter_map { |kind, _, _, hz, volume| volume if kind == :voice && hz.positive? }
  end

  def test_a_held_note_stops_after_the_length_of_its_recording
    log = log_of(frames: 100) do
      organ = instrument :organ, fm: :organ
      pass = 0
      game_loop do
        pass += 1
        organ.play(:C4) if pass == 2
      end
    end

    offs = log.filter_map { |kind, channel, _, hz| channel if kind == :voice && hz.zero? }
    assert_equal [FIRST], offs
  end

  # A play stops quickly when its note ends or is stopped, where a song's part rings on.
  def test_a_note_played_by_name_is_released_fast
    log = log_of(frames: 10) do
      organ = instrument :organ, fm: :organ
      pass = 0
      game_loop do
        pass += 1
        organ.play(:C4) if pass == 2
      end
    end

    heard = log.find { |kind,| kind == :instrument }[2].operators[1]
    assert_operator heard.release, :>, Sounds::BUILT_IN[:organ].fm_instrument.operators[1].release
    assert_operator VBlank::Audio::YM2612Envelope.release_seconds(heard.release, VBlank::Audio::YM2612Envelope.key_code(:C4), Sounds::FALL_DECIBELS), :<, 0.02
  end

  def test_stop_keys_off_the_notes_of_the_instrument
    log = log_of(frames: 20) do
      strings = instrument :strings, fm: :strings
      pass = 0
      game_loop do
        pass += 1
        strings.play(:C4, :E4) if pass == 2
        strings.stop if pass == 5
      end
    end

    assert_equal [FIRST, FIRST + 1], log.filter_map { |kind, channel, _, hz| channel if kind == :voice && hz.zero? }
  end

  # A game on its sound driver's timer plays the sound as a recording, on the one voice recordings
  # have, so a new note stops the last.
  def test_on_a_driver_timer_a_new_note_cuts_off_the_last
    rate = SoundMomentsGame::WAKES
    hit = SoundMomentsGame.chime
    log = log_of(frames: 40) do
      sound_driver(interrupts_per_second: rate)
      sound_effects :sfx, { chime: hit }
      bell = instrument :bell, fm: :bell
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if pass == 2
        bell.play(:E5) if pass == 10
      end
    end

    heard = log.map(&:first).select { |kind| %i[sample stop_sample].include?(kind) }
    assert_equal %i[stop_sample sample stop_sample sample], heard
  end

  # A game that plays one sound by name has it loaded into the voices as it starts, so that no
  # play of the game has to.
  def test_one_sound_alone_is_loaded_before_its_first_play
    log = log_of(frames: 12) do
      bell = instrument :bell, fm: :bell
      frame = 0
      game_loop do
        frame += 1
        bell.play(:C5, :E5) if frame == 8
      end
    end

    loads = log.map(&:first).each_index.select { |at| log[at].first == :instrument }
    struck = log.index { |kind, *| kind == :voice }
    assert_equal 6, loads.size
    assert_operator loads.max, :<, struck
  end

  # A game, or its test, can ask what is sounding: a sound the chip plays is one of them for as
  # long as its recording would be on the other consoles, or until it is stopped.
  def test_a_sound_the_chip_plays_is_sounding_for_as_long_as_its_recording
    game = VBlank.game("CHIPPLAY", consoles: %i[gba genesis]) do
      bell = instrument :bell, fm: :bell
      organ = instrument :organ, fm: :organ
      frame = 0
      game_loop do
        frame += 1
        bell.play(:C5) if frame == 4
        organ.play(:C4) if frame == 8
        organ.stop if frame == 12
      end
    end
    sounding = ->(frames) { game_player.run(game.program(console: :genesis), frames: frames).active_samples }

    assert_equal %i[bell organ], sounding.(10).sort
    assert_equal %i[bell], sounding.(20)
    assert_equal %i[bell], sounding.(80)
    assert_equal [], sounding.(140)
  end

  def self.six_part_song(game, keys, changing_to: nil)
    game.instance_exec do
      song :tune do
        tempo 150
        6.times do |number|
          voice :"part#{number}", plays: keys do
            10.times { note :C4, :eighth }
            10.times { note :D4, :eighth, **(changing_to && number == 5 ? { instrument: changing_to } : {}) }
          end
        end
      end
      play_song :tune
    end
  end

  # A run can end on the very pass of a play, before the wake that would take it on.
  def test_a_sound_played_on_the_last_pass_is_sounding
    game = VBlank.game("CHIPPLAY", consoles: %i[gba genesis]) do
      bell = instrument :bell, fm: :bell
      frame = 0
      game_loop do
        frame += 1
        bell.play(:C5, :E5) if frame == 10
      end
    end

    assert_equal %i[bell bell], game_player.run(game.program(console: :genesis), frames: 10).active_samples
  end

  # A sound lasts a number of frames, however many passes of the game loop those are.
  def test_a_sound_ends_by_the_frame_where_passes_are_longer_than_one
    game = VBlank.game("CHIPSLOW", consoles: %i[gba genesis]) do
      bell = instrument :bell, fm: :bell
      frame = 0
      game_loop do
        frame += 1
        bell.play(:C5) if frame == 2
        wait_vblank
        wait_vblank
        wait_vblank
      end
    end
    program = game.program(console: :genesis)

    assert_equal [:bell], game_player.run(program, frames: 60).active_samples
    assert_equal [], game_player.run(program, frames: 120).active_samples
  end

  # The chip's writes go through the sound processor's queue in a game with a recording, and the
  # Genesis's run holds the chip's registers to the sound log once that queue is empty.
  def test_a_chord_beside_a_recording_is_written_to_the_chip
    log = log_of(frames: 40) do
      keys = instrument :keys, fm: :electric_piano
      hit = sample :hit, pcm: [40, -40] * 200, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        hit.play if pass == 2
        keys.play(:C4, :E4, :G4) if pass == 3
        keys.play(:D4, :F4, :A4) if pass == 20
      end
    end

    assert_equal 6, voices_struck(log).size
  end

  def test_a_song_of_fm_instruments_beside_a_recording_is_written_to_the_chip
    log = log_of(frames: 60) do
      hit = sample :hit, pcm: [40, -40] * 200, rate: 8000
      lead = VBlank::Audio::TwoOperatorSound::BUILT_IN[:electric_piano].fm_instrument
      song :tune do
        tempo 150
        3.times do |number|
          voice :"part#{number}", plays: lead do
            4.times { note :C4, :eighth }
          end
        end
      end
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        hit.play if pass % 8 == 2
      end
    end

    assert_operator voices_struck(log).size, :>=, 6
  end

  # A chord of more notes than the voices a play can have is heard as its first notes, as many as
  # there are voices.
  def test_a_chord_larger_than_its_voices_plays_its_first_notes
    log = log_of(frames: 10) do
      bell = instrument :bell, fm: :bell
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C4, :D4, :E4, :F4, :G4, :A4, :B4, :C5) if pass == 2
      end
    end

    assert_equal [262, 294, 330, 349, 392, 440], notes_struck(log)
  end

  def test_a_muted_play_takes_no_voice_and_cuts_nothing_off
    log = log_of(frames: 20) do
      bell = instrument :bell, fm: :bell
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if pass == 2
        bell.play(:D5, volume: :mute) if pass == 5
        bell.play(:E5) if pass == 8
      end
    end

    assert_equal [FIRST, FIRST + 1], voices_struck(log)
    assert_empty log.select { |kind, _, _, hz| kind == :voice && hz.zero? }
  end

  private def log_of(frames:, &block)
    game = VBlank.game("CHIPPLAY", consoles: %i[gba genesis], &block)
    game_player.run(game.program(console: :genesis), frames: frames).audio
  end

  private def voices_struck(log) = log.filter_map { |kind, channel, _, hz| channel if kind == :voice && hz.positive? }
  private def notes_struck(log) = log.filter_map { |kind, _, _, hz| hz.round if kind == :voice && hz.positive? }
end