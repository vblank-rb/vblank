# frozen_string_literal: true

require "test_helper"

# A sound driver that wakes 60 times a second walks every tick of a song that is due since its
# last wake, in order, so a song may tick faster than the wakes: its notes all play, none skipped
# and none twice, and in a second it plays as many notes as it has ticks a second. Every run plays
# the game and is held to the interpreter, which is the answer key, frame by frame.
class TestSongTicksPerWake < Minitest::Test
  WAKES = 60
  # A rate that every console's timer makes: the Super Nintendo's divides the 8000
  # counts a second of its sound unit by a whole number.
  WAKES_EVERY_TIMER_MAKES = Rational(8000, 160)
  KEYS = %i[C4 E4 G4].freeze
  FREQUENCIES = KEYS.map { |key| VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key) }.freeze

  # A song with a note on each of its ticks (a tick is a sixtieth of a beat), ticking +rate+ times a
  # second for one second, the three keys in turn, played once.
  private def game(rate, wakes: WAKES)
    ticks = rate
    score = VBlank::Audio::Score.new(
      tempo: rate, ticks_per_beat: 60, length: ticks, plays_once: true,
      parts: [VBlank::Audio::Score::Part.new(
        notes: Array.new(ticks) { |tick| VBlank::Audio::Score::Note.new(at: tick, key: KEYS[tick % KEYS.size], length: 1) }
      )]
    )
    VBlank.game("TICKSWAKE", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, { tune: score }
      game_loop { music.play :tune }
    end
  end

  # A console whose cartridge still walks one tick a wake refuses a song faster than the wakes
  # (Console::Description#sound_walks_every_due_tick). A console that makes it drops its line.
  private def skip_where_the_cartridge_walks_one_tick_a_wake
    skip_on_snes "its sound program walks one tick a wake"
  end

  # A console whose sound program walks only so many ticks in a wake
  # (Console::Description#sound_most_ticks_a_wake) refuses a song with more between two wakes in
  # plain words. It is a check of the builds that make a cartridge, so only a run that plays the
  # cartridge meets it: the computer builds play such a song whole, whatever console they play as.
  private def assert_refused_for_ticks_a_wake(rate)
    error = assert_raises(VBlank::IR::Guardrails::ValidationError) { heard(rate, frames: 90) }

    assert_match(/more than \d+ times between two wakes/, error.message)
  end

  private def heard(rate, frames:, wakes: WAKES)
    program = game(rate, wakes: wakes).program(console: VBlank::Testing.console)
    player_run = game_player.run(program, frames: frames)
    player_run.audio.select { |entry| entry[0] == :note }.map(&:last)
  end

  # 90 frames are over a second on any console, the first wake a frame in, so the whole song
  # has played.
  [90, 120, 150, 240, 1440].each do |rate|
    define_method(:"test_a_song_at_#{rate}_ticks_a_second_plays_every_note_in_order") do
      skip_where_the_cartridge_walks_one_tick_a_wake
      most = VBlank::Console.described(VBlank::Testing.console).sound_most_ticks_a_wake
      refused = most && (rate.to_r / WAKES).ceil > most && game_player.is_a?(VBlank::Testing::CartridgeCheckedPlayer)
      return assert_refused_for_ticks_a_wake(rate) if refused

      notes = heard(rate, frames: 90)

      assert_equal Array.new(rate) { |index| FREQUENCIES[index % FREQUENCIES.size] }, notes
    end
  end

  # A sound effect ticking twice a wake starts once, on the first of the wake's ticks, and the
  # second moves it on. Every run is held to the interpreter's log, which says it started once.
  private def effect_game
    keys = %i[C4 E4 G4 C5 E5 G5]
    notes = keys.each_with_index.map { |key, tick| VBlank::Audio::Score::Note.new(at: tick, key: key, length: 1) }
    chime = VBlank::Audio::Score.new(tempo: 60, ticks_per_beat: 60, plays_once: true,
                                     parts: [VBlank::Audio::Score::Part.new(notes: notes)])
    VBlank.game("TICKSFX", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 30
      sfx = sound_effects :sfx, { chime: chime }
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :chime if pass == 3
      end
    end
  end

  def test_a_sound_effect_ticking_faster_than_the_wakes_starts_once
    skip_where_the_cartridge_walks_one_tick_a_wake
    run = game_player.run(effect_game.program(console: VBlank::Testing.console), frames: 30)

    assert_equal 1, run.audio.count { |entry| entry[0] == :sound_effect }
  end

  def test_a_song_ticking_slower_than_the_wakes_still_plays_every_note_in_order
    notes = heard(30, frames: 90, wakes: WAKES_EVERY_TIMER_MAKES)

    assert_equal Array.new(notes.size) { |index| FREQUENCIES[index % FREQUENCIES.size] }, notes
    assert_operator notes.size, :>=, 30
  end
end
