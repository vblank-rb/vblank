# frozen_string_literal: true

require "test_helper"

# Many sound effects asked for in one pass on the Super Nintendo's sound program
# (SNES::Runtime::SoundProgram). The console hands the pass's asks to the sound unit at the blank,
# three bytes and a count at a time through its four mailboxes, and the SPC700 takes each turn and
# answers at once, as the console's own drivers did (fullsnes, "SNES APU Main CPU Communication
# Port"). It decides them afterwards, in its wake, as the interpreter does
# (Reference::Player#request_effect). However many are asked, each pass takes its one frame and
# every effect asked agrees with the interpreter.
class TestSNESEffectAsks < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  # Over the bound: six groups decided at one mark, each cutting its pending one off, take the
  # key-on past its budget (EffectWakeCost#key_on), so a game of them is built for the console's
  # player; here the deciding is held to the interpreter on the program all the same.
  def test_six_effects_of_six_groups_asked_at_once_agree_with_the_interpreter
    effects = (0...6).to_h { |n| [:"g#{n}", one(:C5, group: :"grp#{n}", priority: 1)] }
    assert_asks_agree(effects, every: 4, asked: effects.keys, over_the_bound: true)
  end

  # Sixteen of no group, asked at once: two words of asks, each a turn of the mailboxes, sent last
  # to first and merged into what the sound unit takes in at the mark.
  def test_two_words_of_effects_of_no_group_asked_at_once_agree_with_the_interpreter
    effects = (0...16).to_h { |n| [:"e#{n}", one(:C5)] }
    assert_asks_agree(effects, every: 5, asked: effects.keys)
  end

  # Four groups of two priorities, each asked low, high, low and high again in one pass: chains cut
  # off and asks refused. Over the bound: four groups decided and cut off at one mark, and a song
  # switched to on the same pass, take the key-on past its budget (EffectWakeCost#key_on);
  # here the deciding is held to the interpreter on the program all the same.
  def test_every_effect_of_four_groups_asked_over_and_over_agrees_with_the_interpreter
    effects = (0...8).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n / 2}", priority: 1 + (n % 2), length: 12)] }
    assert_asks_agree(effects, every: 4, asked: effects.keys + effects.keys.reverse + effects.keys, over_the_bound: true)
  end

  # Twelve of no group and four of two groups, asked at once and again in the other order: a word
  # holding both kinds, a word holding only effects of a group, and chains cut off. Over the
  # bound: two words of asks of no group and two groups cut off at one mark take the key-on past
  # its budget (EffectWakeCost#key_on); here the deciding is held to the interpreter on the
  # program all the same.
  def test_two_words_of_both_kinds_asked_over_and_over_agree_with_the_interpreter
    effects = (0...12).to_h { |n| [:"e#{n}", one(:C5)] }
    4.times { |n| effects[:"g#{n}"] = one(:E5, group: :"grp#{n / 2}", priority: 1 + (n % 2), length: 12) }
    assert_asks_agree(effects, every: 5, asked: effects.keys + effects.keys.reverse, over_the_bound: true)
  end

  # Thirty-two one-note effects of no group, asked at once. Over the bound: their starts take the
  # wake past its frame (EffectWakeCost#wake), so a game of them is built for the console's
  # player. On the program all the same, the checked run reports the wakes that end late, and the
  # sound unit starts the effects the interpreter starts, in its order.
  def test_thirty_two_effects_of_no_group_asked_at_once_start_as_the_interpreter_starts_them
    effects = (0...32).to_h { |n| [:"e#{n}", one(:C5)] }
    assert_asks_start_alike_over_their_frame(effects, every: 5, asked: effects.keys)
  end

  # Forty effects, twenty of no group and twenty in five groups of four priorities, every one asked
  # in one pass, the groups low to high and then high to low, so some are cut off and some refused.
  # Over the bound, as the thirty-two are, and its asks take the key-on past its budget too
  # (test_snes_sound_program_cost.rb).
  def test_every_effect_of_a_game_of_forty_asked_at_once_starts_as_the_interpreter_starts_it
    effects = forty_effects
    grouped = effects.keys.grep(/\Ag/)
    asked = effects.keys.grep(/\Ae/) + grouped + grouped.reverse
    assert_asks_start_alike_over_their_frame(effects, every: 6, asked: asked)
  end

  # Two asks of one group, on two passes after a wake that overran its frame: the first pass's asks
  # wait for the next blank and go with the second's, so the sound unit decides both at one mark.
  # It starts one of them, the later, whose note is the one heard after, as the interpreter's is
  # (Reference::Player#request_effect: the second cuts the first off). Played over the bound
  # (EffectWakeCost.passing_over) to make the wake overrun.
  def test_two_asks_of_one_group_decided_at_one_mark_start_one
    effects = (0...64).to_h { |n| [:"e#{n}", one(:C5)] }
    effects[:first] = one(:E5, group: :pair, priority: 1, length: 30)
    effects[:second] = one(:G5, group: :pair, priority: 1, length: 30)
    plain = effects.keys.grep(/\Ae/)
    program = VBlank.game("LATE ASKS", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        plain.each { |name| sfx.play name } if pass == 30
        sfx.play :first if pass == 31
        sfx.play :second if pass == 32
      end
    end.program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::HeadlessRun.new.run(program, frames: 50) }
    paired = ->(audio) { audio.select { |entry| entry.first == :note && entry[1].to_s.match?(/first|second/) } }

    assert_equal paired.call(Reference.new.run(program, frames: 50).audio).last, paired.call(run.whole_audio).last
    assert_equal 1, run.whole_audio.count { |entry| entry.first == :sound_effect && entry.last.to_s.match?(/first|second/) },
                 "one of the pair started"
  end

  private

  # One note of +key+, as an effect with +settings+ (group:, priority:, length:).
  def one(key, **settings) = Score.new(tempo: 150, **settings, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])])

  # Twenty effects of no group, then twenty of five groups, four priorities each.
  def forty_effects
    plain = (0...20).to_h { |n| [:"e#{n}", one(:C5)] }
    grouped = (0...20).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n % 5}", priority: 1 + (n / 5), length: 12)] }
    plain.merge(grouped)
  end

  # A song beside +effects+, every one in +asked+ asked, in that order, on every +every+th pass.
  def game(effects, every, asked)
    VBlank.game("ASKS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = var :pass, 0
      game_loop do
        pass += 1
        asked.each { |name| sfx.play name } if pass % every == 0
      end
    end
  end

  # A game over the bound whose asks at once take its wake past the frame, played on the sound
  # program whatever its effects cost: the checked run fails naming the wakes that ended late, and
  # the effects the sound unit starts, each a :sound_effect entry of its log, are the interpreter's.
  def assert_asks_start_alike_over_their_frame(effects, every:, asked:, frames: 40)
    program = game(effects, every, asked).program(console: :snes)
    refute_predicate SNES::EffectWakeCost.from_program(program), :fits?, "the bound refuses it"
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: frames) }
    end
    assert_match(/ended after the next blank's words had begun/, error.message)
    run = SNES::EffectWakeCost.passing_over { SNES::HeadlessRun.new.run(program, frames: frames) }
    started = ->(audio) { audio.select { |entry| entry.first == :sound_effect }.map(&:last) }
    interpreted = started.call(Reference.new.run(program, frames: frames).audio)
    assert_equal interpreted, started.call(run.whole_audio).first(interpreted.size)
  end

  # A game the bound admits is played as it is built; one +over_the_bound+ is played on the sound
  # program whatever its effects cost (EffectWakeCost.passing_over), and the bound that keeps it
  # off the program has tests of its own (test_snes_sound_program_cost.rb).
  def assert_asks_agree(effects, every:, asked:, frames: 40, over_the_bound: false)
    program = game(effects, every, asked).program(console: :snes)
    assert_equal !over_the_bound, SNES::EffectWakeCost.from_program(program).fits?, "the bound admits it"
    played = lambda do
      assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"
      SNES::CheckedRun.new.run(program, frames: frames)
    end
    run = over_the_bound ? SNES::EffectWakeCost.passing_over(&played) : played.call

    assert_equal [1] * (frames - 1), (1...frames).map { |pass| run.frames_took(pass) }, "every pass takes one frame"
    started = run.audio.select { |entry| entry.first == :sound_effect }.map(&:last).uniq
    assert_operator started.size, :>=, [asked.uniq.size, 4].min, "the effects asked start"
  end
end
