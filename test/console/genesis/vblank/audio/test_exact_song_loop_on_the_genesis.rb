# frozen_string_literal: true

require "test_helper"

# A song that comes round keeps the fraction of a frame its loop has (`exact_loop: true` on its Score).
#
# A loop of 7 ticks at 140 beats a minute and 24 ticks a beat is 7.5 frames long. Rounded once, the
# loop plays as 8 frames every time, so each time round puts the tune another half frame early. With
# the setting, time round n starts on the start of the loop plus n times 7.5, rounded once: 8, 15, 23,
# 30, 38 and so on, and a long run keeps time. The interpreter is the answer key, and the Genesis
# cartridge is checked against it after every pass (game_player), so its player has to count the same.
class TestExactSongLoopOnTheGenesis < Minitest::Test
  Score = VBlank::Audio::Score

  LOOP_FRAMES = 7.5r
  FRAMES = 200
  TIMES_ROUND = 20

  TICK_FRAMES = Rational(60 * 60, 24 * 140)

  private def tune(exact_loop:, loop_from: nil)
    notes = [Score::Note.new(at: 0, key: :C4, length: 1), Score::Note.new(at: 2, key: :E4, length: 1)]
    Score.new(tempo: 140, ticks_per_beat: 24, length: 7, loop_from: loop_from, exact_loop: exact_loop,
              parts: [Score::Part.new(notes: notes)])
  end

  private def game(exact_loop:, loop_from: nil)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    tunes = [tune(exact_loop: exact_loop, loop_from: loop_from)]
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The frame each time the song strikes a note, from the interpreter's log.
  private def strikes_of(program)
    player = Reference.new
    strikes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| strikes << frame if entry.first == :note && entry[2].positive? }
      logged = player.audio.size
    end
    player.run(program, frames: FRAMES)
    strikes
  end

  def test_each_time_round_starts_where_the_exact_loop_length_puts_it
    program = game(exact_loop: true)
    game_player.run(program, frames: FRAMES)
    strikes = strikes_of(program)
    first = strikes.first
    # Each time round strikes the note at tick 0, then the one at tick 2.
    key = (0...TIMES_ROUND).flat_map { |n| [first + (LOOP_FRAMES * n).round, first + (LOOP_FRAMES * n).round + 2] }

    assert_equal key, strikes.first(key.size)
  end

  def test_a_loop_after_an_introduction_starts_each_time_round_where_start_plus_length_puts_it
    program = game(exact_loop: true, loop_from: 2)
    game_player.run(program, frames: FRAMES)
    strikes = strikes_of(program)
    first = strikes.first
    start = 2 * TICK_FRAMES
    length = 5 * TICK_FRAMES
    key = [first] + (0...TIMES_ROUND).map { |n| first + (start + (length * n)).round }

    assert_equal key, strikes.first(key.size)
  end

  # A tick is 5/3 of a frame at this tempo, so a loop of 4 ticks is 20/3 frames and each note of it falls
  # a different fraction of a frame into its time round.
  FIVE_THIRDS = Rational(5, 3)
  FOUR_NOTES = %i[C4 E4 G4 B4].freeze

  private def four_note_game
    notes = FOUR_NOTES.each_with_index.map { |key, tick| Score::Note.new(at: tick, key: key, length: 1) }
    score = Score.new(tempo: 90, ticks_per_beat: 24, length: 4, exact_loop: true, parts: [Score::Part.new(notes: notes)])
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # Every note of every time round is struck on round(exact time of the note), rounded once from the song's
  # start, not on the round's own rounded start plus the note's rounded place in it.
  def test_every_note_of_a_later_time_round_is_struck_where_its_exact_time_puts_it
    program = four_note_game
    game_player.run(program, frames: FRAMES)
    strikes = strikes_of(program)
    first = strikes.first
    key = (0...TIMES_ROUND).flat_map do |round|
      FOUR_NOTES.each_index.map { |tick| first + ((FIVE_THIRDS * 4 * round) + (FIVE_THIRDS * tick)).round }
    end

    assert_equal key, strikes.first(key.size)
  end

  # A tick is 10/9 of a frame, so a loop of 10 ticks is 100/9 frames and a note on tick 3 is struck a different fraction of a
  # frame off its frame on each time round. Each of its drops, every tick, falls on the frame its own tick does: the
  # frame nearest the note's exact time in the song plus the ticks to the drop, on every time round, not just the first.
  TEN_NINTHS = Rational(10, 9)
  FALL_TICK = 3

  private def falling_game
    notes = [Score::Note.new(at: FALL_TICK, key: :A4, length: 4, fall: { steps: 4, every: 1 })]
    score = Score.new(tempo: 3240, ticks_per_beat: 1, length: 10, exact_loop: true, parts: [Score::Part.new(notes: notes)])
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The frame and fall of each time the song strikes the falling note, from the interpreter's log.
  private def falling_strikes_of(program)
    player = Reference.new
    strikes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| strikes << [frame, entry[10]] if entry.first == :voice && entry[3].positive? && entry[10] }
      logged = player.audio.size
    end
    player.run(program, frames: FRAMES)
    strikes
  end

  def test_each_drop_of_a_fall_lands_on_its_tick_on_every_time_round
    program = falling_game
    game_player.run(program, frames: FRAMES)
    strikes = falling_strikes_of(program)
    origin = strikes.first.first - (TEN_NINTHS * FALL_TICK).round
    rounds = 5
    wanted = (0...rounds).map do |round|
      (0..3).map { |drop| origin + ((TEN_NINTHS * ((10 * round) + FALL_TICK + drop))).round }
    end
    heard = strikes.first(rounds).map do |frame, fall|
      [frame, *(1..3).map { |drop| frame + (0..10).find { |frames| fall.attenuation_at(0, frames) >= 4 * drop } }]
    end

    assert_equal wanted, heard
  end

  def test_a_loop_that_keeps_no_fraction_comes_round_every_whole_frames
    program = game(exact_loop: false)
    strikes = strikes_of(program)

    assert_equal [2, 6], strikes.each_cons(2).map { |a, b| b - a }.uniq.sort
  end
end
