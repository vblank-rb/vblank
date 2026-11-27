# frozen_string_literal: true

require "test_helper"

# The interpreter's sound program on the blank clock: each sound event with the moment of the wake that
# made it (Reference#timed_audio). A moment is master clock cycles from the start of pass 0, and an
# Advance frame is 280,896 of them (Console::Description), so blank k is at k * 280,896.
class TestSoundProgram < Minitest::Test
  Wake = VBlank::IR::Backends::Reference::Wake

  Score = VBlank::Audio::Score

  FRAME = 280_896

  # A song of 60 ticks a second (tempo 150, 24 ticks a beat), one frame a tick: notes at ticks 0, 10 and
  # 20, coming round at 96. A chime of one hit on the noise voice, so the two take no voice from each
  # other.
  private def tune = Score.new(tempo: 150, length: 96, parts: [Score::Part.new(notes: [0, 10, 20].map { |at| Score::Note.new(at: at, key: :C4) })])
  private def chime = Score.new(plays_once: true, parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5)])])

  # The song named on the game loop's first pass, the chime asked for on its second. The pass that sets
  # the game up comes before them, so the loop's first pass is the run's second.
  private def game
    music = tune
    bell = chime
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    b.instance_eval do
      enable_sound
      effects = sound_effects :sfx, { chime: bell }
      tunes = songs :music, [music]
      count = var(:count, 0)
      game_loop do
        tunes.play 0 if count == 0
        effects.play :chime if count == 1
        count.store! count + 1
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

  # The loop's first pass ends at blank 2, so the song starts on blank 2's wake: its notes at ticks 0,
  # 10, 20 are on blanks 2, 12 and 22. The chime asked in the next pass starts at blank 3.
  def test_a_plain_games_sound_is_all_on_blanks
    player = Reference.new.run(game, frames: 30)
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

  # Every pass set as 30 frames long. The loop's first spans blanks 31 to 60, so the song it names
  # starts at its end, blank 60, where the old model started it at blank 31: its notes at ticks 10 and
  # 20 fall on blanks 70 and 80, inside the next pass, each at its own blank. The chime that pass asks
  # for starts at its end, blank 90.
  def test_a_slow_passs_song_plays_on_at_each_blank_and_its_request_waits_for_its_end
    player = Reference.new.frames_each_pass { 30 }.run(game, frames: 4)
    song = notes_of(player, :"music.0")
    effect = player.timed_audio.find { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

    assert_equal [60, 70, 80].map { |k| [k * FRAME, Wake.blank(k)] }, song.map { |t| [t.moment, t.wake] }
    assert_equal [90 * FRAME, Wake.blank(90)], [effect.moment, effect.wake]
  end
end
