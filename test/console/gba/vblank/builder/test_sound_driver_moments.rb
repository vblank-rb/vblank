# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Where the interpreter's sound program hears each request on an Advance's sound driver timer: the
# timer clock of exact moments (IR::SoundTimeline, Reference::SoundProgram). The C, JavaScript and
# Ruby builds play it on the same moments.
#
# A frame is 280,896 cycles, and a timer of 100 a second wakes every 4,194,304/25, its wake j at
# 280,896 + j * 4,194,304/25.
class TestSoundDriverMoments < Minitest::Test
  Wake = VBlank::IR::Backends::Reference::Wake

  def setup = skip_on_cartridge_builds("sound on the sound driver's timer")

  private def started(player) = player.timed_audio.select { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

  # 100 wakes a second on the Advance, the effects on the song's tempo (`effects_tempo: :song`) and
  # keyed on a tick (`effects_start: :on_next_tick`). The song's tempo of 50 ticks a second adds
  # half a tick a wake, so its count comes round on every second wake, the even ones: wake 1, before
  # any song, adds the effects' half a tick. Pass 0's requests are stamped at blank 2 (561,792):
  # wake 1 (448,668.2) is before it and wake 2 (616,440.3) picks them up, so the song starts there
  # and walks its first tick on wake 2, then every even wake. The chime keys on that tick, its
  # second hit two ticks on, wake 6, with the song's note.
  #
  # Ten minutes on, pass 35,000 asks again, stamped at blank 35,002 (9,831,921,792): j >= 35,001 *
  # 280,896 * 25 / 4,194,304 = 58,601.1 puts the pick-up on wake 58,602, a tick, and the second hit
  # on wake 58,606: still on the song's tick, and logged with its note.
  def test_a_songs_note_and_an_effects_due_on_one_tick_are_on_one_wake_over_ten_minutes
    driver = { interrupts_per_second: 100, effects_tempo: :song, effects_start: :on_next_tick }
    program = SoundMomentsGame.program(console: :gba, driver: driver, chime_on: { 0 => nil, 35_000 => nil }, song_on: { 0 => nil })
    player = game_player.run(program, frames: 35_010)
    chime = SoundMomentsGame.notes_of(player, :"sfx.chime").map { |t| t.wake.number }
    song = SoundMomentsGame.notes_of(player, :"music.0").map { |t| t.wake.number }

    assert_equal [2, 6, 58_602, 58_606], chime
    assert_equal 2, song.first
    chime.each { |wake| assert_includes song, wake, "the song's note on wake #{wake}" }
  end

  private def effects_started(player) = player.timed_audio.select { |timed| timed.entry.first == :sound_effect }.map { |t| [t.entry.last, t.wake] }

  ADVANCE_DRIVER = { interrupts_per_second: 100, effects_tempo: :song }.freeze

  # A game with songs on the driver's timer and no sound effects, the driver described by +driver+,
  # naming its song (+music+) as it sets up and setting the music silent there when +silent+.
  private def songs_alone(driver, silent: false, music: SoundMomentsGame.tune)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    b.instance_eval do
      enable_sound
      sound_driver(**driver)
      tunes = songs :music, [music]
      tunes.play 0
      music_volume 0 if silent
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end

  # A game of songs alone wakes on the timer all the same. The song named as the game sets up is
  # stamped at blank 1 (280,896) and picked up on wake 1 (448,668.2), and at half a tick a wake it
  # walks its ticks on wakes 2, 4 and 6.
  def test_a_game_of_songs_alone_wakes_on_the_timer
    player = game_player.run(songs_alone({ interrupts_per_second: 100 }), frames: 8)

    assert_equal [Wake.timer(2), Wake.timer(4), Wake.timer(6)], SoundMomentsGame.notes_of(player, :"music.0").first(3).map(&:wake)
  end

  # ...and keeps the driver's habits about its count. On the song's tempo, its start on wake 1 sets
  # the count to 255/256 of a tick, which comes round at once: ticks on wakes 1, 2, 4. Set silent as
  # it sets up, with the ticks stopped while the music is silent, it never ticks. A song whose tempo
  # changes walks each stretch at its own step. At 200 wakes a second (wake j at 280,896 + j *
  # 83,886.08) its first four ticks, at 50 a second, add a quarter of a tick a wake, and from tick 4
  # at 100 a second half. Named as the game sets up (stamped at blank 1, 280,896), it is picked up
  # on wake 1 (364,782.1) and its count, from nought, comes round on wakes 4, 8, 12 and 16 (ticks 0
  # to 3). The wait after tick 3 is at tick 3's tempo, so tick 4 is on wake 20, and ticks 5 to 7 on
  # wakes 22, 24 and 26.
  def test_a_song_whose_tempo_changes_walks_each_stretch_at_its_own_step
    changing = SoundMomentsGame.tune.with(tempo: [[0, 125], [4, 250]])
    player = game_player.run(songs_alone({ interrupts_per_second: 200 }, music: changing), frames: 12)

    assert_equal [4, 8, 12, 16, 20, 22, 24, 26], SoundMomentsGame.notes_of(player, :"music.0").first(8).map { |timed| timed.wake.number }
  end

  def test_a_game_of_songs_alone_keeps_the_drivers_count
    song_tempo = { interrupts_per_second: 100, effects_tempo: :song }
    set = game_player.run(songs_alone(song_tempo.merge(tick_count_at_song_start: 255/256r)), frames: 8)
    silent = game_player.run(songs_alone(song_tempo.merge(silent_music_stops_ticks: true), silent: true), frames: 8)

    assert_equal [1, 2, 4], SoundMomentsGame.notes_of(set, :"music.0").first(3).map { |timed| timed.wake.number }
    assert_empty SoundMomentsGame.notes_of(silent, :"music.0")
  end

  private def wakes_of(player, name) = SoundMomentsGame.notes_of(player, name).map { |t| t.wake.number }

  # The song starts on wake 2 (as above). With the count set to 255/256 of a tick (0xFF00) at its
  # start, wake 2 adds that share and comes round at once: the song's first tick is on wake 2. The
  # count is left at 0xFE00, and from there half a tick a wake comes round on wakes 3, 5, 7. With no
  # count named, the count has added the effects' half a tick on wake 1, before any song, and comes
  # round on wakes 2, 4, 6, 8.
  def test_a_songs_start_sets_its_tempo_count
    set = game_player.run(SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER.merge(tick_count_at_song_start: 255/256r),
                                                     song_on: { 0 => nil }), frames: 8)
    free = game_player.run(SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, song_on: { 0 => nil }), frames: 8)

    assert_equal [2, 3, 5, 7], wakes_of(set, :"music.0").first(4)
    assert_equal [2, 4, 6, 8], wakes_of(free, :"music.0").first(4)
  end

  # With the effects on their own tempo (`effects_tempo: :own`), a song's start sets the effects'
  # count. The chime, 50 ticks a second, adds half a tick a wake from power-on, so its count comes
  # round on the even wakes. The song and the chime pass 0 asks for are both picked up on wake 2,
  # where the song's start sets the effects' count to 255/256 of a tick (0xFF00): adding that share
  # comes round at once, and leaves 0xFE00, so the ticks after are on wakes 3, 5, 7. The chime is
  # keyed on wake 2 and moves on on the ticks of wakes 3 and 5, its second hit two ticks on: on wake
  # 5. With no count named, the ticks stay on the even wakes and its second hit is on wake 6.
  def test_on_their_own_tempo_a_songs_start_sets_the_effects_count
    own = { interrupts_per_second: 100, effects_tempo: :own }
    set = game_player.run(SoundMomentsGame.program(console: :gba, driver: own.merge(tick_count_at_song_start: 255/256r),
                                                   song_on: { 0 => nil }, chime_on: { 0 => nil }), frames: 8)
    free = game_player.run(SoundMomentsGame.program(console: :gba, driver: own, song_on: { 0 => nil }, chime_on: { 0 => nil }), frames: 8)

    assert_equal [2, 5], wakes_of(set, :"sfx.chime")
    assert_equal [2, 6], wakes_of(free, :"sfx.chime")
  end

  # On the song's tempo the effects count on while no song plays, at the last song's tempo. The
  # song, 25 ticks a second, adds a quarter of a tick a wake from wake 2, on the half that wake 1
  # added before any song, and comes round on wakes 3, 7, 11 and every fourth after. It is stopped
  # in pass 10 (stamped at blank 12, 3,370,752: wake 19 at 3,468,567.0 picks it up). A chime asked
  # for in pass 20 (blank 22, 6,179,712: j >= 21 * 280,896 * 25 / 4,194,304 = 35.2, wake 36) keys
  # its first hit there, and its second two ticks on, on wake 43, where its own tempo would have put
  # it on 40.
  def test_on_the_songs_tempo_the_effects_count_at_the_last_songs_once_it_is_stopped
    program = SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, song_on: { 0 => nil },
                                       tune: SoundMomentsGame.tune(ticks_per_beat: 12),
                                       stop_on: [10], chime_on: { 20 => nil })
    player = game_player.run(program, frames: 40)

    assert_equal [36, 43], wakes_of(player, :"sfx.chime")
  end

  # An effect waiting for its tick is its group's one. The song at 25 ticks a second (12 a beat)
  # adds a quarter of a tick a wake: started on wake 2, where `tick_count_at_song_start: 0` clears
  # the count, it first comes round on wake 5. The chime pass 0 asks for is picked up on wake 2 and
  # waits; the bell pass 1 asks for (stamped at blank 3, 842,688) is picked up on wake 4
  # (951,984.6), cuts the waiting chime off, and alone starts on wake 5.
  def test_an_effect_waiting_for_its_tick_is_cut_off_by_its_group
    driver = ADVANCE_DRIVER.merge(effects_start: :on_next_tick, tick_count_at_song_start: 0)
    program = SoundMomentsGame.program(console: :gba, driver: driver, tune: SoundMomentsGame.tune(ticks_per_beat: 12),
                                       chime: SoundMomentsGame.chime(group: :voice), song_on: { 0 => nil },
                                       chime_on: { 0 => nil }, bell_on: { 1 => nil })
    player = game_player.run(program, frames: 10)

    assert_equal [[:"sfx.bell", Wake.timer(5)]], effects_started(player)
  end

  # While the music is silent (`music_volume 0`) a driver with `silent_music_stops_ticks` adds
  # nothing to its counts: the song set silent in pass 0 never ticks, and a chime keyed on a tick
  # never starts. The same game with the music heard keys the chime on wake 2, the song's first
  # tick.
  def test_silent_music_stops_the_ticks
    driver = ADVANCE_DRIVER.merge(effects_start: :on_next_tick, silent_music_stops_ticks: true)
    silent = game_player.run(SoundMomentsGame.program(console: :gba, driver: driver, song_on: { 0 => nil }, chime_on: { 0 => nil },
                                                        silent_on: 0), frames: 30)
    heard = game_player.run(SoundMomentsGame.program(console: :gba, driver: driver, song_on: { 0 => nil }, chime_on: { 0 => nil }),
                              frames: 30)

    assert_empty started(silent)
    assert_equal [Wake.timer(2)], started(heard).map(&:wake)
  end
end
