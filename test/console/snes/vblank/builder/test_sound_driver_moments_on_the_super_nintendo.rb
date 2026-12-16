# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Where the interpreter's sound program hears each request on a Super Nintendo's sound driver timer:
# the timer clock of exact moments (IR::SoundTimeline, Reference::SoundProgram). The C, JavaScript
# and Ruby builds play it on the same moments.
#
# A frame is 357,366 master cycles and a line 1,364, and the timer of 8000/96 a second wakes every
# 22,909,088/89 cycles, its wake j at 357,366 + j * 22,909,088/89 (the first one wake after the
# first frame is shown).
class TestSoundDriverMomentsOnTheSuperNintendo < Minitest::Test
  Wake = VBlank::IR::Backends::Reference::Wake

  def setup = skip_on_cartridge_builds("sound on the sound driver's timer")

  SNES_FRAME = 357_366
  SNES_WAKE = Rational(22_909_088, 89)

  private def started(player) = player.timed_audio.select { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

  private def effects_started(player) = player.timed_audio.select { |timed| timed.entry.first == :sound_effect }.map { |t| [t.entry.last, t.wake] }

  # Row 100 of pass 29, which starts at blank 30, is at 30 * 357,366 + 100 * 1,364 = 10,857,380.
  # Wake 40 is before it (10,653,585.3) and wake 41 after it, at 971,078,182/89 (10,910,990.8, row
  # 139.3 of that frame): the chime starts there, in the asking pass's own frame. The old model put
  # the row a frame late, after wake 42. The same request with no row is stamped at the pass's end,
  # blank 31 (11,078,346), and heard on wake 42 (11,168,396.3).
  def test_a_request_at_a_row_is_heard_on_the_first_wake_after_it_in_its_own_frame
    at_row = game_player.run(SoundMomentsGame.program(chime_on: { 29 => 100 }), frames: 40)
    plain = game_player.run(SoundMomentsGame.program(chime_on: { 29 => nil }), frames: 40)

    assert_equal [[Rational(971_078_182, 89), Wake.timer(41)]], started(at_row).map { |t| [t.moment, t.wake] }
    assert_equal [Wake.timer(42)], started(plain).map(&:wake)
  end

  # Every sound the driver's wakes make is at its wake's moment, 357,366 + j * 22,909,088/89 cycles.
  # Before blank 36,000 the timer has woken 49,978 times (j < 35,999 * 357,366 * 89 / 22,909,088 =
  # 49,978.2), and the song's count, at 50 ticks a second over 83 1/3 wakes, comes round on one wake
  # in two or in one, so its last note before then is on wake 49,977 or 49,978.
  def test_the_timers_grid_over_36000_frames_lands_where_the_rationals_say
    player = game_player.run(SoundMomentsGame.program(song_on: { 0 => nil }), frames: 36_000)
    timed = player.timed_audio.select { |t| t.wake&.timer? }

    timed.each { |t| assert_equal SNES_FRAME + (t.wake.number * SNES_WAKE), t.moment }
    assert_includes 49_977..49_978, SoundMomentsGame.notes_of(player, :"music.0").last.wake.number
  end

  # Named, the timer's first wake is half a second in, 21,477,270 / 2 = 10,738,635 cycles, and the
  # chime pass 0 asks for (stamped at blank 2, 714,732) is picked up there. Left out, the first wake
  # is one after the first frame is shown, 54,714,662/89 (614,771.5): before the stamp, so wake 2
  # (872,177.0) picks it up.
  def test_the_timers_first_wake_can_be_named
    named = game_player.run(SoundMomentsGame.program(driver: { interrupts_per_second: SoundMomentsGame::WAKES, first_wake_at: 1/2r },
                                                       chime_on: { 0 => nil }), frames: 40)
    free = game_player.run(SoundMomentsGame.program(chime_on: { 0 => nil }), frames: 40)

    assert_equal [[10_738_635, Wake.timer(1)]], started(named).map { |t| [t.moment, t.wake] }
    assert_equal [Wake.timer(2)], started(free).map(&:wake)
  end

  # Pass 29 asks for the chime at row 10 (10,734,620) and the bell at row 100 (10,857,380): both
  # after wake 40 (10,653,585.3) and before wake 41 (10,910,990.8). A driver that keeps the last
  # request hears only the bell there; VBlank's own way hears both.
  def test_a_driver_keeping_the_last_request_hears_only_the_last_before_a_wake
    asks = { chime_on: { 29 => 10 }, bell_on: { 29 => 100 } }
    last = game_player.run(SoundMomentsGame.program(driver: { interrupts_per_second: SoundMomentsGame::WAKES, keeps_last_request: true },
                                                      **asks), frames: 40)
    every = game_player.run(SoundMomentsGame.program(**asks), frames: 40)

    assert_equal [[:"sfx.bell", Wake.timer(41)]], effects_started(last)
    assert_equal [[:"sfx.chime", Wake.timer(41)], [:"sfx.bell", Wake.timer(41)]], effects_started(every)
  end

  # The music volume is a request too, stamped at the end of the pass that sets it. Pass 29 sets it
  # to 0 and ends at blank 31 (11,078,346). Wake 41 (10,910,990.8) falls inside that pass and still
  # plays the song at full; wake 42 (11,168,396.3) is the first to hear the silence, and writes the
  # sounding note quiet there.
  def test_a_wake_inside_a_pass_hears_the_music_volume_of_its_own_moment
    player = game_player.run(SoundMomentsGame.program(song_on: { 0 => nil }, silent_on: 29), frames: 40)
    quiet = player.timed_audio.find { |timed| timed.entry.first == :loudness && timed.entry.last.zero? }

    assert_equal Wake.timer(42), quiet.wake
  end

  # The game's own beep in pass 28 is stamped at that pass's end, blank 30 (10,720,980), after wakes
  # 39 (10,396,180.0) and 40 (10,653,585.3), which fall inside the pass, and at 0.6 of a tick a wake
  # the song ticks on one of them at least: so the log has that note before the beep, as the two
  # happened, and the whole log is in the order of its moments.
  def test_the_games_own_sound_is_logged_in_the_order_of_its_moment
    player = game_player.run(SoundMomentsGame.program(song_on: { 0 => nil }, beep_on: [28]), frames: 40)
    beep = player.timed_audio.find { |timed| timed.entry.first == :beep }

    assert_equal 30 * SNES_FRAME, beep.moment
    refute_empty SoundMomentsGame.notes_of(player, :"music.0").select { |timed| [39, 40].include?(timed.wake.number) }
    assert_equal player.timed_audio.map(&:entry), player.audio
  end
end
