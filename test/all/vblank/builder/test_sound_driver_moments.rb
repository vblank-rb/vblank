# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Where the interpreter's sound program hears each request on its sound driver's timer: the timer clock
# of exact moments (IR::SoundTimeline, Reference::SoundProgram). The C, JavaScript and Ruby builds play
# it on the same moments, and every console's cartridge refuses a game on the timer until its own sound
# program is made (Guardrails::Checks::SoundDriverNotMadeYet), so these skip on the cartridges' runs.
#
# On the Super Nintendo a frame is 357,366 master cycles and a line 1,364, and the timer of 8000/96 a
# second wakes every 22,909,088/89 cycles, its wake j at 357,366 + j * 22,909,088/89 (the first one wake
# after the first frame is shown). On the Advance a frame is 280,896 cycles, and a timer of 100 a second
# wakes every 4,194,304/25, its wake j at 280,896 + j * 4,194,304/25.
class TestSoundDriverMoments < Minitest::Test
  Wake = VBlank::IR::Backends::Reference::Wake

  def setup = skip_on_cartridge_builds("sound on the sound driver's timer")

  SNES_FRAME = 357_366
  SNES_WAKE = Rational(22_909_088, 89)

  private def started(player) = player.timed_audio.select { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

  # Row 100 of pass 29, which starts at blank 30, is at 30 * 357,366 + 100 * 1,364 = 10,857,380. Wake 40
  # is before it (10,653,585.3) and wake 41 after it, at 971,078,182/89 (10,910,990.8, row 139.3 of that
  # frame): the chime starts there, in the asking pass's own frame. The old model put the row a frame late,
  # after wake 42. The same request with no row is stamped at the pass's end, blank 31 (11,078,346), and
  # heard on wake 42 (11,168,396.3).
  def test_a_request_at_a_row_is_heard_on_the_first_wake_after_it_in_its_own_frame
    at_row = game_player.run(SoundMomentsGame.program(chime_on: { 29 => 100 }), frames: 40)
    plain = game_player.run(SoundMomentsGame.program(chime_on: { 29 => nil }), frames: 40)

    assert_equal [[Rational(971_078_182, 89), Wake.timer(41)]], started(at_row).map { |t| [t.moment, t.wake] }
    assert_equal [Wake.timer(42)], started(plain).map(&:wake)
  end

  # Every sound the driver's wakes make is at its wake's moment, 357,366 + j * 22,909,088/89 cycles.
  # Before blank 36,000 the timer has woken 49,978 times (j < 35,999 * 357,366 * 89 / 22,909,088 =
  # 49,978.2), and the song's count, at 50 ticks a second over 83 1/3 wakes, comes round on one wake in
  # two or in one, so its last note before then is on wake 49,977 or 49,978.
  def test_the_timers_grid_over_36000_frames_lands_where_the_rationals_say
    player = game_player.run(SoundMomentsGame.program(song_on: { 0 => nil }), frames: 36_000)
    timed = player.timed_audio.select { |t| t.wake&.timer? }

    timed.each { |t| assert_equal SNES_FRAME + (t.wake.number * SNES_WAKE), t.moment }
    assert_includes 49_977..49_978, SoundMomentsGame.notes_of(player, :"music.0").last.wake.number
  end

  # 100 wakes a second on the Advance, the effects on the song's tempo (`effects_tempo: :song`) and keyed
  # on a tick (`effects_start: :on_next_tick`). The song's tempo of 50 ticks a second adds half a tick a
  # wake, so its count comes round on every second wake. Pass 0's requests are stamped at blank 2
  # (561,792): wake 1 (448,668.2) is before it and wake 2 (616,440.3) picks them up, so the song starts
  # there and walks its first tick on wake 3, then every odd wake. The chime waits for that tick and keys
  # there, its second hit two ticks on, wake 7, with the song's note.
  #
  # Ten minutes on, pass 35,000 asks again, stamped at blank 35,002 (9,831,921,792): j >= 35,001 * 280,896 *
  # 25 / 4,194,304 = 58,601.1 puts the pick-up on wake 58,602, the next tick is wake 58,603, and the second
  # hit wake 58,607: still on the song's tick, and logged with its note.
  def test_a_songs_note_and_an_effects_due_on_one_tick_are_on_one_wake_over_ten_minutes
    driver = { interrupts_per_second: 100, effects_tempo: :song, effects_start: :on_next_tick }
    program = SoundMomentsGame.program(console: :gba, driver: driver, chime_on: { 0 => nil, 35_000 => nil }, song_on: { 0 => nil })
    player = game_player.run(program, frames: 35_010)
    chime = SoundMomentsGame.notes_of(player, :"sfx.chime").map { |t| t.wake.number }
    song = SoundMomentsGame.notes_of(player, :"music.0").map { |t| t.wake.number }

    assert_equal [3, 7, 58_603, 58_607], chime
    assert_equal 3, song.first
    chime.each { |wake| assert_includes song, wake, "the song's note on wake #{wake}" }
  end

  private def effects_started(player) = player.timed_audio.select { |timed| timed.entry.first == :sound_effect }.map { |t| [t.entry.last, t.wake] }

  # Named, the timer's first wake is half a second in, 21,477,270 / 2 = 10,738,635 cycles, and the chime
  # pass 0 asks for (stamped at blank 2, 714,732) is picked up there. Left out, the first wake is one
  # after the first frame is shown, 54,714,662/89 (614,771.5): before the stamp, so wake 2 (872,177.0)
  # picks it up.
  def test_the_timers_first_wake_can_be_named
    named = game_player.run(SoundMomentsGame.program(driver: { interrupts_per_second: SoundMomentsGame::WAKES, first_wake_at: 1/2r },
                                                       chime_on: { 0 => nil }), frames: 40)
    free = game_player.run(SoundMomentsGame.program(chime_on: { 0 => nil }), frames: 40)

    assert_equal [[10_738_635, Wake.timer(1)]], started(named).map { |t| [t.moment, t.wake] }
    assert_equal [Wake.timer(2)], started(free).map(&:wake)
  end

  # Pass 29 asks for the chime at row 10 (10,734,620) and the bell at row 100 (10,857,380): both after
  # wake 40 (10,653,585.3) and before wake 41 (10,910,990.8). A driver that keeps the last request hears
  # only the bell there; VBlank's own way hears both.
  def test_a_driver_keeping_the_last_request_hears_only_the_last_before_a_wake
    asks = { chime_on: { 29 => 10 }, bell_on: { 29 => 100 } }
    last = game_player.run(SoundMomentsGame.program(driver: { interrupts_per_second: SoundMomentsGame::WAKES, keeps_last_request: true },
                                                      **asks), frames: 40)
    every = game_player.run(SoundMomentsGame.program(**asks), frames: 40)

    assert_equal [[:"sfx.bell", Wake.timer(41)]], effects_started(last)
    assert_equal [[:"sfx.chime", Wake.timer(41)], [:"sfx.bell", Wake.timer(41)]], effects_started(every)
  end

  ADVANCE_DRIVER = { interrupts_per_second: 100, effects_tempo: :song }.freeze

  # A game with songs on the driver's timer and no sound effects, the driver described by +driver+, naming
  # its song (+music+) as it sets up and setting the music silent there when +silent+.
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

  # A game of songs alone wakes on the timer all the same. The song named as the game sets up is stamped
  # at blank 1 (280,896) and picked up on wake 1 (448,668.2), and at half a tick a wake it walks its ticks
  # on wakes 2, 4 and 6.
  def test_a_game_of_songs_alone_wakes_on_the_timer
    player = game_player.run(songs_alone({ interrupts_per_second: 100 }), frames: 8)

    assert_equal [Wake.timer(2), Wake.timer(4), Wake.timer(6)], SoundMomentsGame.notes_of(player, :"music.0").first(3).map(&:wake)
  end

  # ...and keeps the driver's habits about its count. On the song's tempo, its start on wake 1 sets the
  # count to 255/256 of a tick, which comes round at once: ticks on wakes 1, 2, 4. Set silent as it sets up,
  # with the ticks stopped while the music is silent, it never ticks.
  # A song whose tempo changes walks each stretch at its own step. At 200 wakes a second (wake j at 280,896
  # + j * 83,886.08) its first four ticks, at 50 a second, add a quarter of a tick a wake, and from tick 4 at
  # 100 a second half. Named as the game sets up (stamped at blank 1, 280,896), it is picked up on wake 1
  # (364,782.1) and its count, from nought, comes round on wakes 4, 8, 12 and 16 (ticks 0 to 3). The wait
  # after tick 3 is at tick 3's tempo, so tick 4 is on wake 20, and ticks 5 to 7 on wakes 22, 24 and 26.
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

  # The song starts on wake 2 (as above). With the count set to 255/256 of a tick (0xFF00) at its start,
  # wake 2 adds that share and comes round at once: the song's first tick is on wake 2. The count is left
  # at 0xFE00, and from there half a tick a wake comes round on wakes 3, 5, 7. With no count named, the
  # count stands at nought as the song starts and comes round on wakes 3, 5, 7, 9.
  def test_a_songs_start_sets_its_tempo_count
    set = game_player.run(SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER.merge(tick_count_at_song_start: 255/256r),
                                                     song_on: { 0 => nil }), frames: 8)
    free = game_player.run(SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, song_on: { 0 => nil }), frames: 8)

    assert_equal [2, 3, 5, 7], wakes_of(set, :"music.0").first(4)
    assert_equal [3, 5, 7, 9], wakes_of(free, :"music.0").first(4)
  end

  # With the effects on their own tempo (`effects_tempo: :own`), a song's start sets the effects' count. The
  # chime, 50 ticks a second, adds half a tick a wake from power-on, so its count comes round on the even
  # wakes. The song and the chime pass 0 asks for are both picked up on wake 2, where the song's start sets
  # the effects' count to 255/256 of a tick (0xFF00): adding that share comes round at once, and leaves
  # 0xFE00, so the ticks after are on wakes 3, 5, 7. The chime is keyed on wake 2 and moves on on the ticks
  # of wakes 3 and 5, its second hit two ticks on: on wake 5. With no count named, the ticks stay on the even
  # wakes and its second hit is on wake 6.
  def test_on_their_own_tempo_a_songs_start_sets_the_effects_count
    own = { interrupts_per_second: 100, effects_tempo: :own }
    set = game_player.run(SoundMomentsGame.program(console: :gba, driver: own.merge(tick_count_at_song_start: 255/256r),
                                                   song_on: { 0 => nil }, chime_on: { 0 => nil }), frames: 8)
    free = game_player.run(SoundMomentsGame.program(console: :gba, driver: own, song_on: { 0 => nil }, chime_on: { 0 => nil }), frames: 8)

    assert_equal [2, 5], wakes_of(set, :"sfx.chime")
    assert_equal [2, 6], wakes_of(free, :"sfx.chime")
  end

  # On the song's tempo the effects tick only while a song plays. The chime asked for in pass 0, with no
  # song, keys its first hit on its pick-up, wake 2 (`effects_start: :at_once`), and its second never comes.
  # With the song stopped in pass 10 (stamped at blank 12, 3,370,752: wake 19 at 3,468,567.0 picks it up), a
  # chime asked for in pass 20 (blank 22, 6,179,712: j >= 21 * 280,896 * 25 / 4,194,304 = 35.2, wake 36)
  # keys there and holds still too.
  def test_on_the_songs_tempo_the_effects_hold_still_while_no_song_plays
    alone = game_player.run(SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, chime_on: { 0 => nil }), frames: 30)
    stopped = game_player.run(SoundMomentsGame.program(console: :gba, driver: ADVANCE_DRIVER, song_on: { 0 => nil }, stop_on: [10],
                                                         chime_on: { 20 => nil }), frames: 40)

    assert_equal [2], wakes_of(alone, :"sfx.chime")
    assert_equal [36], wakes_of(stopped, :"sfx.chime")
  end

  # An effect waiting for its tick is its group's one. The song at 25 ticks a second (12 a beat) adds a
  # quarter of a tick a wake: started on wake 2, it first comes round on wake 5. The chime pass 0 asks for
  # is picked up on wake 2 and waits; the bell pass 1 asks for (stamped at blank 3, 842,688) is picked up on
  # wake 4 (951,984.6), cuts the waiting chime off, and alone starts on wake 5.
  def test_an_effect_waiting_for_its_tick_is_cut_off_by_its_group
    driver = ADVANCE_DRIVER.merge(effects_start: :on_next_tick)
    program = SoundMomentsGame.program(console: :gba, driver: driver, tune: SoundMomentsGame.tune(ticks_per_beat: 12),
                                       chime: SoundMomentsGame.chime(group: :voice), song_on: { 0 => nil },
                                       chime_on: { 0 => nil }, bell_on: { 1 => nil })
    player = game_player.run(program, frames: 10)

    assert_equal [[:"sfx.bell", Wake.timer(5)]], effects_started(player)
  end

  # While the music is silent (`music_volume 0`) a driver with `silent_music_stops_ticks` adds nothing to its
  # counts: the song set silent in pass 0 never ticks, and a chime keyed on a tick never starts. The same
  # game with the music heard keys the chime on wake 3, the song's first tick.
  def test_silent_music_stops_the_ticks
    driver = ADVANCE_DRIVER.merge(effects_start: :on_next_tick, silent_music_stops_ticks: true)
    silent = game_player.run(SoundMomentsGame.program(console: :gba, driver: driver, song_on: { 0 => nil }, chime_on: { 0 => nil },
                                                        silent_on: 0), frames: 30)
    heard = game_player.run(SoundMomentsGame.program(console: :gba, driver: driver, song_on: { 0 => nil }, chime_on: { 0 => nil }),
                              frames: 30)

    assert_empty started(silent)
    assert_equal [Wake.timer(3)], started(heard).map(&:wake)
  end

  # The music volume is a request too, stamped at the end of the pass that sets it. Pass 29 sets it to 0
  # and ends at blank 31 (11,078,346). Wake 41 (10,910,990.8) falls inside that pass and still plays the
  # song at full; wake 42 (11,168,396.3) is the first to hear the silence, and writes the sounding note
  # quiet there.
  def test_a_wake_inside_a_pass_hears_the_music_volume_of_its_own_moment
    player = game_player.run(SoundMomentsGame.program(song_on: { 0 => nil }, silent_on: 29), frames: 40)
    quiet = player.timed_audio.find { |timed| timed.entry.first == :loudness && timed.entry.last.zero? }

    assert_equal Wake.timer(42), quiet.wake
  end

  # The game's own beep in pass 28 is stamped at that pass's end, blank 30 (10,720,980), after wakes 39
  # (10,396,180.0) and 40 (10,653,585.3), which fall inside the pass, and at 0.6 of a tick a wake the song
  # ticks on one of them at least: so the log has that note before the beep, as the two happened, and the
  # whole log is in the order of its moments.
  def test_the_games_own_sound_is_logged_in_the_order_of_its_moment
    player = game_player.run(SoundMomentsGame.program(song_on: { 0 => nil }, beep_on: [28]), frames: 40)
    beep = player.timed_audio.find { |timed| timed.entry.first == :beep }

    assert_equal 30 * SNES_FRAME, beep.moment
    refute_empty SoundMomentsGame.notes_of(player, :"music.0").select { |timed| [39, 40].include?(timed.wake.number) }
    assert_equal player.timed_audio.map(&:entry), player.audio
  end
end
