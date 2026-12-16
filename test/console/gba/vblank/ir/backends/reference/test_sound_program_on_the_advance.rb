# frozen_string_literal: true

require "test_helper"

# The games the sound program's tests on the blank clock play, shared with the interpreter's own tests of
# passes that take several frames (test/interpreter/vblank/ir/backends/reference/test_slow_pass_sound.rb).
module BlankClockSoundGames
  Wake = VBlank::IR::Backends::Reference::Wake
  Score = VBlank::Audio::Score

  # A moment is master clock cycles from the start of pass 0, and an Advance frame is 280,896 of them
  # (Console::Description), so blank k is at k * 280,896.
  FRAME = 280_896

  # A song of 60 ticks a second (tempo 150, 24 ticks a beat), one frame a tick: notes at ticks 0, 10 and
  # 20, coming round at 96. A chime of one hit on the noise voice, so the two take no voice from each
  # other.
  private def tune = Score.new(tempo: 150, length: 96, parts: [Score::Part.new(notes: [0, 10, 20].map { |at| Score::Note.new(at: at, key: :C4) })])
  private def chime = Score.new(plays_once: true, parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5)])])

  # The song named on the game loop's first pass, the chime asked for on its second. The pass that sets
  # the game up comes before them, so the loop's first pass is the run's second. With +this_frame+ the
  # song is named `this_frame: true`, and on the pass whose count is +halt_on+ the game beeps and halts.
  private def game(this_frame: false, halt_on: nil)
    music = tune
    bell = chime
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    b.instance_eval do
      enable_sound
      define_sound :ping, frequency: 1500, duty: :half, decay: :none, volume: 15
      effects = sound_effects :sfx, { chime: bell }
      tunes = songs :music, [music]
      count = var(:count, 0)
      game_loop do
        tunes.play 0, this_frame: this_frame if count == 0
        effects.play :chime if count == 1
        if halt_on && count == halt_on
          beep :ping
          halt
        end
        count = count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # The notes +name+ struck, each with its moment.
  private def notes_of(player, name)
    player.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[1] == name && timed.entry[2].positive? }
  end
end

# The interpreter's sound program on the blank clock: each sound event with the moment of the wake that
# made it (Reference#timed_audio).
class TestSoundProgramOnTheAdvance < Minitest::Test
  include BlankClockSoundGames

  def setup = skip_on_cartridge_builds("the moment of each sound (timed_audio)")

  # The loop's first pass ends at blank 2, so the song starts on blank 2's wake: its notes at ticks 0,
  # 10, 20 are on blanks 2, 12 and 22. The chime asked in the next pass starts at blank 3.
  def test_a_plain_games_sound_is_all_on_blanks
    player = game_player.run(game, frames: 30)
    song = notes_of(player, :"music.0")
    effect = player.timed_audio.find { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

    assert_equal [[2 * FRAME, Wake.blank(2)], [12 * FRAME, Wake.blank(12)], [22 * FRAME, Wake.blank(22)]], song.map { |t| [t.moment, t.wake] }
    assert_equal [3 * FRAME, Wake.blank(3)], [effect.moment, effect.wake]
    player.timed_audio.each do |timed|
      assert_equal 0, timed.moment % FRAME, "#{timed.entry.inspect} is on a blank"
      assert_nil timed.sample, "the Advance's sound unit keeps no clock of its own"
    end
    assert_equal player.audio.size, player.timed_audio.size, "every entry of the log, each once"
  end

  # Named `this_frame: true` in the loop's first pass, which starts at blank 1, the song starts there, in
  # that blank's wake: its first note is at blank 1. Its second, ten ticks on, is on blank 11.
  def test_a_song_named_this_frame_is_timed_at_the_blank_its_pass_starts_at
    player = game_player.run(game(this_frame: true), frames: 30)

    assert_equal [[FRAME, Wake.blank(1)], [11 * FRAME, Wake.blank(11)]], notes_of(player, :"music.0").first(2).map { |t| [t.moment, t.wake] }
  end

  # The pass whose count is 2 spans blanks 3 to 4. It beeps and halts, and the beep is the game's own
  # sound of that pass, stamped at its end, blank 4, with no wake.
  def test_a_halting_passs_own_sound_is_timed_at_its_end
    player = game_player.run(game(halt_on: 2), frames: 30)
    beep = player.timed_audio.find { |timed| timed.entry.first == :beep }

    refute_nil beep, "the beep is timed"
    assert_equal [4 * FRAME, nil], [beep.moment, beep.wake]
  end
end
