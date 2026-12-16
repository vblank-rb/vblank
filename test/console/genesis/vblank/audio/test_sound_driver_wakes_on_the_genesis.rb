# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game on a sound driver's timer plays its sound on the timer's wakes, one wake of the player each
# (Genesis::Runtime::Wakes), and what the game asks for is heard on the wake after the pass that
# asked ends. The cartridge is held to the interpreter's sound log after every pass (game_player),
# so a wake played a frame early or late, or a request heard before its pass ended, fails here by
# name.
class TestSoundDriverWakesOnTheGenesis < Minitest::Test
  Game = SoundMomentsGame

  FRAMES = 150

  private def played(**options)
    player = game_player
    player.run(Game.program(console: :genesis, **options), frames: FRAMES)
    player
  end

  def test_a_song_and_effects_asked_on_different_passes
    played(song_on: { 1 => nil }, chime_on: { 40 => nil, 75 => nil }, bell_on: { 41 => nil }, stop_on: [120])
  end

  def test_a_song_replaced_by_another_and_asked_again
    played(song_on: { 1 => nil }, second_tune: Game.tune(ticks_per_beat: 12), switch_on: 60)
  end

  def test_a_driver_whose_effects_tick_on_the_song_and_whose_song_start_sets_the_count
    driver = { interrupts_per_second: Game::WAKES, effects_tempo: :song, tick_count_at_song_start: Rational(255, 256) }
    played(driver: driver, song_on: { 1 => nil }, chime_on: { 30 => nil, 90 => nil })
  end

  def test_a_driver_whose_effects_tick_on_the_song_but_no_song_is_playing
    played(driver: { interrupts_per_second: Game::WAKES, effects_tempo: :song }, chime_on: { 30 => nil })
  end

  def test_a_driver_whose_first_wake_is_named
    played(driver: { interrupts_per_second: Game::WAKES, first_wake_at: Rational(3, 100) }, song_on: { 1 => nil }, chime_on: { 20 => nil })
  end

  def test_the_music_volume_set_in_a_pass_is_heard_from_the_wake_after_it
    played(song_on: { 1 => nil }, silent_on: 50)
  end

  def test_effects_that_cut_each_other_off_and_take_the_song_s_voices
    driver = { interrupts_per_second: Game::WAKES, effects_take_voices_from_song: true }
    played(driver: driver, chime: Game.chime(group: :one), song_on: { 1 => nil }, chime_on: { 30 => nil, 60 => nil }, bell_on: { 31 => nil, 62 => nil })
  end

  def test_a_song_and_effects_asked_in_the_same_pass
    played(song_on: { 5 => nil }, chime_on: { 5 => nil }, bell_on: { 5 => nil })
  end

  # The pass that ends in a halt is never followed by a wake, but the beep it made is still heard
  # and logged (Reference::SoundProgram#finish_run).
  def test_a_beep_in_the_pass_that_halts_is_still_made
    played(song_on: { 1 => nil }, beep_on: [8], halt_on: 8)
  end

  # A recording played in a pass is logged as the interpreter logs it, among the wakes' notes.
  def test_a_recording_played_beside_a_song_and_an_effect_on_the_timer
    tune = Game.tune
    hit = Game.chime
    clip = Array.new(64) { |i| (i < 32 ? 40 : -40) }
    game = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    game.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: Game::WAKES
      effects = sound_effects :sfx, { chime: hit }
      tunes = songs :music, [tune]
      shout = sample(:clip, pcm: clip, rate: 13_000)
      count = var(:count, 0)
      game_loop do
        tunes.play 0 if count == 1
        effects.play :chime if count == 20
        shout.play if count == 30
        shout.play if count == 31
        count = count + 1
        wait_vblank
      end
    end
    game.finalize_program
    game_player.run(game.program, frames: FRAMES)
  end

  def test_a_game_beeping_beside_a_song_on_the_timer
    played(song_on: { 1 => nil }, beep_on: [30, 31, 80], chime_on: { 33 => nil })
  end
end
