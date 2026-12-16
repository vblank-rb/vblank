# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# A song whose parts each loop on their own (`length:` on a Score's part). The interpreter is the answer
# key, and the Genesis cartridge, and the C, JavaScript and Ruby builds as the Genesis, are checked
# against it after every pass (game_player), so each player has to bring every part round at its own length.
#
# A tick is one frame at 150 beats a minute and 24 ticks a beat. The parts are 10, 16 and 7 frames long, and
# their loops do not line up for 560 frames.
class TestPartLoopsOnTheGenesis < Minitest::Test
  include FMPartTests

  Score = VBlank::Audio::Score

  FRAMES = 130

  private def note(at, key, length: 2) = Score::Note.new(at: at, key: key, length: length)

  private def tune
    squares = Score::Part.new(notes: [note(0, :C4), note(4, :E4)], length: 10)
    second = Score::Part.new(notes: [note(0, :G4), note(3, :A4), note(8, :B4)], length: 16, loop_from: 3)
    noise = Score::Part.new(notes: [Score::Note.new(at: 0, hz: 4000, length: 1)], plays: :noise, length: 7)
    fm = Score::Part.new(notes: [note(1, :C3, length: 4), note(6, :G3, length: 3)], plays: organ_instrument, length: 12, loop_from: 6)
    Score.new(tempo: 150, ticks_per_beat: 24, parts: [squares, second, noise, fm])
  end

  private def game(score, volume: nil)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        music_volume volume if volume && count == 20
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The frame each time a note sounds, by the pitch it sounds, from the interpreter's log.
  private def strikes_of(program)
    player = Reference.new
    strikes = Hash.new { |hash, key| hash[key] = [] }
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| strikes[entry[2].round] << frame if entry.first == :note && entry[2].positive? }
      logged = player.audio.size
    end
    player.run(program, frames: FRAMES)
    strikes
  end

  def test_the_interpreter_brings_each_part_round_at_its_own_length
    strikes = strikes_of(game(tune))
    first = strikes[262].first

    assert_equal [0, 10, 20, 30], strikes[262].first(4).map { |frame| frame - first }
    assert_equal [0, 7, 14, 21], strikes[4000].first(4).map { |frame| frame - first }
    # The second part plays its first note once, and loops from its second.
    assert_equal [0], strikes[392].map { |frame| frame - first }
    assert_equal [3, 16, 29, 42], strikes[440].first(4).map { |frame| frame - first }
  end

  def test_the_cartridge_and_every_build_play_alike
    game_player.run(game(tune), frames: FRAMES)
  end

  # A music volume that moves while the parts loop on their own sounds each part's held note again at the new level.
  def test_the_cartridge_and_every_build_play_alike_while_the_music_volume_moves
    game_player.run(game(tune, volume: 50), frames: FRAMES)
  end
end
