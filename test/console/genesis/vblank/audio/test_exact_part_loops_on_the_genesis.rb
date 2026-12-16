# frozen_string_literal: true

require "test_helper"

# A Score whose parts each loop on their own and keep the fraction of a frame their loop has (`exact_loop: true`
# beside `length:` on each part). At 140 beats a minute and 24 ticks a beat a tick is 15/14 of a frame, so a loop
# of 7 ticks is 7.5 frames and one of 5 ticks about 5.36. Each part puts time round n on the start of its loop plus
# n times its exact length, rounded once, whatever the other part is doing. The interpreter is the answer key, and
# the cartridge, and the computer builds, are checked against it after every pass (game_player).
class TestExactPartLoopsOnTheGenesis < Minitest::Test
  Score = VBlank::Audio::Score

  FRAMES = 160
  TICK_FRAMES = Rational(60 * 60, 24 * 140)
  TIMES_ROUND = 12

  private def tune
    long = Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 1, volume: 15, fall: { steps: 4, every: 1 })], length: 7)
    short = Score::Part.new(notes: [Score::Note.new(at: 3, key: :E4, length: 1)], length: 5)
    Score.new(tempo: 140, ticks_per_beat: 24, exact_loop: true, parts: [long, short])
  end

  private def game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    tunes = [tune]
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

  # The frames each time the song strikes the note of +hertz+, from the interpreter's log.
  private def strikes_of(program, hertz)
    player = Reference.new
    strikes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| strikes << frame if entry.first == :note && entry[2] == hertz }
      logged = player.audio.size
    end
    player.run(program, frames: FRAMES)
    strikes
  end

  def test_each_part_starts_each_time_round_where_its_own_exact_length_puts_it
    program = game
    game_player.run(program, frames: FRAMES)
    first_long = strikes_of(program, 262).first
    long = (0...TIMES_ROUND).map { |n| first_long + (Rational(15, 2) * n).round }
    short_first = strikes_of(program, 330).first
    short = (0...TIMES_ROUND).map { |n| (short_first - (3 * TICK_FRAMES).round) + ((5 * TICK_FRAMES * n) + (3 * TICK_FRAMES)).round }

    assert_equal long, strikes_of(program, 262).first(TIMES_ROUND)
    assert_equal short, strikes_of(program, 330).first(TIMES_ROUND)
  end
end
