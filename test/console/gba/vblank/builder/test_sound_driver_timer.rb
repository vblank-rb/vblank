# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Sound effects and songs walking their notes on a sound driver's timer (`sound_driver
# interrupts_per_second:`), each note on the wake whose tempo count comes round. The C, JavaScript
# and Ruby builds play them as the interpreter does, and every console's cartridge refuses a game on
# the timer until its own sound program is made (Guardrails::Checks::SoundDriverNotMadeYet), so
# these skip on the cartridges' runs.
#
# On the Advance a frame is 280,896 master cycles and a second 16,777,216, so blank k is at k *
# 280,896, and a timer of W a second wakes every 16,777,216 / W cycles, its wake j at 280,896 + j *
# 16,777,216 / W (the first one wake after the first frame is shown). A request with no row is
# stamped at the blank that ends its pass, and the first wake after the stamp picks it up. The game
# loop's pass numbered c starts at blank c + 1 and ends at blank c + 2, the pass that sets the game
# up coming first.
#
# The games whose notes are counted here name a count (`tick_count_at_song_start: 0`, no song to set
# it), so their effects stay on the driver's one count and are not laid out on the wakes. The
# effects' tempo count adds its step on every wake from power-on, the effect's ticks a second over
# the wakes', in 65536ths, rounded down as a driver adds a whole number: a tick is a wake where it
# comes round. An effect starts on the wake that picks it up (`effects_start: :at_once`), its first
# note keyed there, and moves on a note on each tick after that wake.
class TestSoundDriverTimer < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Wake = VBlank::IR::Backends::Reference::Wake

  FRAME = 280_896

  def setup = skip_on_cartridge_builds("sound on the sound driver's timer")

  # An effect of 120 ticks a second (tempo 150, 48 ticks a beat), a note on each of its first four
  # ticks.
  private def run_of_four = Score.new(tempo: 150, ticks_per_beat: 48, length: 4, plays_once: true,
                                      parts: [Part.new(notes: %i[A5 E5 A5 E5].each_with_index.map { |key, at| Note.new(at: at, key: key, length: 1) })])

  # A game on the Advance whose driver wakes +wakes+ times a second, asking for +effect+ on each
  # pass of +asked_on+, and naming +tune+ (if any) as it sets up.
  private def game(effect:, wakes:, asked_on:, tune: nil, **driver)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    b.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: wakes, **driver
      effects = sound_effects :sfx, { chime: effect }
      songs(:music, [tune]).play 0 if tune
      count = var(:count, 0)
      game_loop do
        asked_on.each { |pass| effects.play :chime if count == pass }
        count = count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # Each sounding note of +name+, as [wake number, pitch].
  private def notes_of(player, name) = SoundMomentsGame.notes_of(player, name).map { |timed| [timed.wake.number, timed.entry[2].round] }

  # At 240 wakes a second, four come in a frame: wake j at 280,896 + j * 69,905.07. The effect's
  # step is 120/240 of a tick, 32,768, so its count comes round on every even wake. Asked in pass 0,
  # stamped at blank 2 (561,792), it is picked up on wake 5 (630,421.3), the first after it, and
  # keyed there; its next notes are on the ticks of wakes 6, 8 and 10 (700,326.4, 840,136.5 and
  # 979,946.7). Wakes 5 to 8 are in frame 2 (561,792 to 842,688), so three of its notes sound in one
  # frame.
  def test_several_ticks_in_one_frame_each_play_on_their_wake
    player = game_player.run(game(effect: run_of_four, wakes: 240, asked_on: [0], tick_count_at_song_start: 0), frames: 12)
    notes = SoundMomentsGame.notes_of(player, :"sfx.chime")

    assert_equal [5, 6, 8, 10], notes.map { |timed| timed.wake.number }
    assert_equal [2, 2, 2, 3], notes.map { |timed| timed.moment.div(FRAME) }
  end

  # An effect ranked below the song playing starts where it is picked up, as one above it does: on
  # wake 5, whether or not that wake holds a tick.
  def test_an_effect_below_the_song_starts_where_it_is_picked_up
    tune = Score.new(tempo: 150, priority: 200, parts: [Part.new(notes: [Note.new(at: 0, key: :C4, length: 8)])])
    quiet = Score.new(tempo: 150, ticks_per_beat: 48, length: 4, plays_once: true, priority: 10,
                      parts: [Part.new(plays: :noise, notes: [Note.new(at: 0, key: :E5), Note.new(at: 3, key: :A5)])])
    player = game_player.run(game(effect: quiet, wakes: 240, asked_on: [0], tune: tune), frames: 12)
    started = player.timed_audio.find { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

    assert_equal Wake.timer(5), started.wake
    assert_equal 5, SoundMomentsGame.notes_of(player, :"sfx.chime").first.wake.number
  end

  # A first note one tick long, then a second, asked for again while it still sounds. Asked in pass
  # 0 it is picked up on wake 5, as above; asked in pass 3, stamped at blank 5 (1,404,480), on wake
  # 17 (1,469,282.1). Each ask starts it from its first note, alone on its wake, and its second note
  # is on the next tick, wakes 6 and 18.
  def test_a_one_tick_first_note_is_alone_on_its_wake_on_every_ask
    step = Score.new(tempo: 150, ticks_per_beat: 48, length: 14, plays_once: true,
                     parts: [Part.new(notes: [Note.new(at: 0, key: :E5, length: 1), Note.new(at: 1, key: :B5, length: 2)])])
    player = game_player.run(game(effect: step, wakes: 240, asked_on: [0, 3], tick_count_at_song_start: 0), frames: 12)
    by_wake = notes_of(player, :"sfx.chime").group_by(&:first).transform_values { |notes| notes.map(&:last) }

    assert_equal({ 5 => [659], 6 => [988], 17 => [659], 18 => [988] }, by_wake.slice(5, 6, 17, 18))
  end

  # The sound program keeps all a pass sends, as many as it sends: here 300 beeps of the game's own
  # and 1,100 asks for an effect, all in pass 2. The beeps are heard as the pass ends, every one of
  # them, and the effect starts once, on the first wake after it.
  def test_a_pass_that_sends_many_requests_keeps_them_all
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    effect = run_of_four
    b.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: 240
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      effects = sound_effects :sfx, { chime: effect }
      count = var(:count, 0)
      game_loop do
        if count == 2
          repeat(300) { beep :ping }
          repeat(1100) { effects.play :chime }
        end
        count = count + 1
        wait_vblank
      end
    end
    b.finalize_program
    player = game_player.run(b.program, frames: 8)

    assert_equal 300, player.audio.count { |entry| entry.first == :beep }
    assert_equal 1, player.audio.count { |entry| entry == [:sound_effect, :"sfx.chime"] }
  end

  ADVANCE_DRIVER = { interrupts_per_second: 100, effects_tempo: :song }.freeze

  private def wakes_of(player, name) = SoundMomentsGame.notes_of(player, name).map { |timed| timed.wake.number }

  # On the song's tempo, the count goes on at that tempo after a song that plays once ends. Its
  # eight ticks, at half a tick a wake, are on wakes 2 to 16 (started on wake 2, the first after its
  # stamp at blank 2, on the half a tick wake 1 added before any song), and the count comes round on
  # every even wake after. The chime pass 20 asks for (stamped at blank 22, 6,179,712, picked up on
  # wake 36 at 6,320,693.8) keys its first hit there and its second, two ticks on, on wake 40.
  def test_on_the_songs_tempo_the_effects_go_on_at_it_once_a_song_that_plays_once_ends
    once = SoundMomentsGame.tune.with(plays_once: true)
    program = SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, tune: once, song_on: { 0 => nil }, chime_on: { 20 => nil })
    player = game_player.run(program, frames: 40)

    assert_equal [2, 4, 6, 8, 10, 12, 14, 16], wakes_of(player, :"music.0")
    assert_equal [36, 40], wakes_of(player, :"sfx.chime")
  end

  # The effects follow a switch to a song of another tempo. The first song, 50 ticks a second, adds
  # half a tick a wake from wake 2 and comes round on the even wakes, so its count stands at nought
  # after wake 18. Pass 10 names the second, 25 ticks a second (stamped at blank 12, 3,370,752,
  # picked up on wake 19 at 3,468,567.0), which adds a quarter: round on wake 22, its first note,
  # and every fourth wake from there. The chime pass 20 asks for is keyed on wake 36 and moves on on
  # the ticks of wakes 38 and 42, its second hit two ticks on: on wake 42, where the first song's
  # tempo would have put it on 40.
  def test_on_the_songs_tempo_the_effects_follow_a_switch_to_another_tempo
    program = SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, song_on: { 0 => nil }, chime_on: { 20 => nil },
                                       second_tune: SoundMomentsGame.tune(ticks_per_beat: 12), switch_on: 10)
    player = game_player.run(program, frames: 40)

    assert_equal [22, 26, 30], wakes_of(player, :"music.1").first(3)
    assert_equal [36, 42], wakes_of(player, :"sfx.chime")
  end

  # Over a long run on their own tempo the effects' notes keep to the driver's count. At 250 wakes a
  # second an effect of 120 ticks a second adds floor(120/250 * 65536) = 31,457 a wake, a little
  # under 0.48 of a tick. Asked in pass 35,000, stamped at blank 35,002 (9,831,921,792), it is
  # picked up on wake 146,503 (9,831,930,798.6), with the count at 53,351 from power-on. Its ticks
  # after are on wakes 146,504, 146,506 and 146,508, where exact shares of 0.48 would put them on
  # 146,505, 146,507 and 146,509: the count a driver keeps in whole numbers drifts from the exact
  # tempo, and the notes follow the count.
  def test_on_their_own_tempo_the_effects_walk_the_drivers_count_over_a_long_run
    player = game_player.run(game(effect: run_of_four, wakes: 250, asked_on: [35_000], tick_count_at_song_start: 0), frames: 35_010)

    assert_equal [146_503, 146_504, 146_506, 146_508], wakes_of(player, :"sfx.chime")
  end
end
