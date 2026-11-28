# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the sound program (SNES::Runtime::SoundProgram) costs on the Super Nintendo, measured in bsnes.
#
# A retail driver runs on the SPC700 and hears the game only through the four mailboxes, so the
# main processor's share of the sound is a write of a few bytes to them for what the pass asked
# (fullsnes, "SNES APU Main CPU Communication Port"). The budget is the design's (sound on the sound
# program's own clock, section 4.3): at most one line a frame with nothing asked (the frame mark),
# and one more mailbox turn for each turn the pass's asks take. The asks of eight effects take one
# turn.
#
# On the sound unit, a note's key-on is written within 149 samples of its wake, the latest the
# retail driver the design was measured against took, whatever the effects asked at that wake.
class TestSNESSoundProgramCost < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  LINE_CLOCKS = 1364
  FRAME_CLOCKS = 262 * LINE_CLOCKS
  MARK_BUDGET = LINE_CLOCKS # the frame mark, with nothing asked
  TURN_BUDGET = LINE_CLOCKS # each mailbox turn of the asks, the sound unit answering at once
  KEY_ON_SAMPLES = 149
  KEY_ON = 0x4C
  PORT_ZERO = 0x2140
  FRAME_SAMPLES = 533 # 32,000 samples a second over about 60 frames
  DSP_VOICES = 4          # The voices the program plays on: two squares, the wave and the noise

  def test_the_frame_mark_costs_at_most_a_line_a_frame
    assert_operator sound_clocks(0, 0), :<=, MARK_BUDGET, "with nothing asked"
  end

  # The pass's end makes its requests the next mark's (rt_spc_publish), a copy of a few words: at most
  # a line with nothing asked, and a turn's budget more for the word of asks of a pass that asked.
  def test_the_pass_end_publishes_its_requests_in_at_most_a_line_and_a_turn
    { [0, 0] => 0, [4, 4] => 1 }.each do |(plain, grouped), turns|
      cost = sound_clocks(plain, grouped, /\Art_spc_publish/)
      assert_operator cost, :<=, LINE_CLOCKS + (turns * TURN_BUDGET),
                      "#{plain} of no group and #{grouped} in groups asked a pass: #{cost.round} master clocks"
    end
  end

  # Asked every pass, [of no group, in groups of two priorities] => the mailbox turns they take: one
  # effect, eight of no group, eight in four groups, and four of each.
  ASKED = { [1, 0] => 1, [8, 0] => 1, [0, 8] => 1, [4, 4] => 1 }.freeze

  def test_the_asks_cost_a_mailbox_turn_for_each_eight_effects
    ASKED.each do |(plain, grouped), turns|
      cost = sound_clocks(plain, grouped)
      assert_operator cost, :<=, MARK_BUDGET + (turns * TURN_BUDGET),
                      "#{plain} of no group and #{grouped} in groups asked a pass cost #{cost.round} master clocks"
    end
  end

  # Every effect of a game of eight asked in one pass, all started in the one wake, and the song's
  # notes beside them: each key-on of a wake within KEY_ON_SAMPLES of the console's first word to the
  # sound unit at that blank.
  def test_a_key_on_is_written_soon_after_its_wake_with_every_effect_asked
    wakes = wake_key_ons(game(8, 0, every: 4), frames: 60)

    refute_empty wakes, "the wakes key notes on"
    assert_key_ons_soon(wakes)
  end

  # One effect of two squares, a wave and a noise part, asked every twenty passes, a note on each at
  # its start and again a frame or two later: the wakes key every voice, each note within
  # KEY_ON_SAMPLES of its blank.
  def test_a_key_on_is_written_soon_after_its_wake_with_effects_on_every_voice
    wakes = wake_key_ons(game_over_two_squares(staggered(1, [nil, nil, :sine, :noise]), every: 20, second: false), frames: 60)

    every_voice = (1 << DSP_VOICES) - 1
    assert(wakes.any? { |keyed| keyed.map(&:last).reduce(:|) == every_voice }, "a wake keys every voice")
    assert_key_ons_soon(wakes)
  end

  # The bound the build holds a game of sound effects to (SNES::EffectWakeCost), against bsnes. Each
  # shape is played on the program whatever the bound says, its effects asked in one pass and asked
  # two passes apart, latest first, so the later notes of all of them fall on one wake. The latest
  # key-on the bound foresees is never earlier than the latest measured, and a shape it admits keys
  # every note within KEY_ON_SAMPLES. Each shape is [effects, the kind of each part (nil for a
  # square), whether each part has a second note, whether the song has a second square, which no
  # effect takes, and whether the bound admits it].
  BOUND_SHAPES = {
    "one effect" => [1, [nil], true, false, true],
    "eight of one part" => [8, [nil], true, false, true],
    "nineteen of one part, a note each" => [19, [nil], false, false, true],
    "one of four parts" => [1, [nil, nil, :sine, :noise], true, false, true],
    "four of two squares" => [4, [nil, nil], true, false, true],
    "two of three parts, over a note on a voice of their own" => [2, [nil, :sine, :noise], true, true, false],
    "eight of one part, over a note on a voice of their own" => [8, [nil], true, true, false]
  }.freeze

  def test_the_effects_bound_foresees_every_key_on_measured
    BOUND_SHAPES.each do |shape, (count, kinds, again, second, admitted)|
      effects = staggered(count, kinds, again: again)
      bound = SNES::EffectWakeCost.of(game_over_two_squares(effects, every: 80, second: second).program(console: :snes))
      foreseen = bound.reckoned.key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE
      assert_equal admitted, bound.fits?, "#{shape}: admitted, a key-on foreseen #{foreseen} samples after its blank"
      { "asked in one pass" => {}, "asked two passes apart" => effects.keys.each_with_index.to_h { |name, n| [name, 40 - (2 * n)] } }.each do |timing, asked_at|
        game = game_over_two_squares(effects, every: 80, second: second, asked_at: asked_at)
        measured = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 200) }.map { |keyed| keyed.map(&:first).max }.max

        assert_operator foreseen, :>=, measured, "#{shape}, #{timing}: the latest key-on foreseen against the latest measured, in samples"
        assert_operator measured, :<=, KEY_ON_SAMPLES, "#{shape}, #{timing}: admitted, the latest key-on measured" if admitted
      end
    end
  end

  # At the bound's edge: nineteen one-note effects fit (measured above), and twenty do not.
  def test_the_effects_bound_refuses_one_effect_past_its_edge
    edge = ->(count) { SNES::EffectWakeCost.of(game_over_two_squares(staggered(count, [nil], again: false), every: 80, second: false).program(console: :snes)) }

    assert_predicate edge.call(19), :fits?
    refute_predicate edge.call(20), :fits?
  end

  # A game over the bound stays on the console's own player: thirty-two effects whose starts put the
  # song's note on a voice of its own past KEY_ON_SAMPLES (over 500 samples measured on the program).
  def test_a_game_over_the_effects_bound_stays_on_the_console_player
    program = game_over_two_squares(staggered(32, [nil]), every: 40).program(console: :snes)

    refute SNES::EffectWakeCost.of(program).fits?
    refute SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the console's player"
  end

  private

  # +count+ effects of a part of each of +kinds+ (nil for a square), each a note at its start and,
  # where +again+, another a frame or two after the one before's.
  def staggered(count, kinds, again: true)
    (0...count).to_h do |n|
      starts = again ? [0, 6 + (2 * n)] : [0]
      parts = kinds.map { |plays| Score::Part.new(plays: plays, notes: starts.map { |at| Score::Note.new(at: at, key: :C4) }) }
      [:"e#{n}", Score.new(tempo: 150, parts: parts)]
    end
  end

  # One note of +key+, as an effect with +settings+.
  def one(key, **settings) = Score.new(tempo: 150, **settings, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])])

  # A song, +plain+ effects of no group and +grouped+ in groups of two priorities, all of them asked
  # every +every+ passes; with none, one effect never asked.
  def game(plain, grouped, every: 1)
    effects = (0...plain).to_h { |n| [:"e#{n}", one(:C5)] }
    grouped.times { |n| effects[:"g#{n}"] = one(:E5, group: :"grp#{n / 2}", priority: 1 + (n % 2), length: 12) }
    asked = effects.keys
    effects[:quiet] = one(:G5) if effects.empty?
    VBlank.game("ASK COST", consoles: %i[gba snes]) do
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

  # The master clocks a frame the blank's sound work takes: the frame mark, with the asks it sends
  # (SNESProfiler, each routine's share of the frames measured); or the routines +named+ match.
  def sound_clocks(plain, grouped, named = /\Art_spc_(frame_mark|mark|asks_sent)/)
    # The main processor's share alone: played on the program whatever its effects cost there.
    rom = SNES::EffectWakeCost.passing_over { game(plain, grouped).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    assert rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    readings = rom.profile(out: StringIO.new, settle: 10, frames: 120).runtime
    readings.select { |row| row.routine.to_s.match?(named) }.sum { |row| row.share * FRAME_CLOCKS }
  end

  # A song of two squares (one where +second+ is false), each a note every frame, under +effects+,
  # all of them asked every +every+ passes; or, where +asked_at+ names an effect, at that pass of
  # each +every+.
  def game_over_two_squares(effects, every:, second: true, asked_at: {})
    VBlank.game("ASK VOICES", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900
        voice(:lead) { 32.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
        voice(:second) { 32.times { |i| note(i.even? ? :G4 : :A4, :sixteenth) } } if second
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name if pass % every == asked_at.fetch(name, 0) }
      end
    end
  end

  # Each wake's key-ons over +frames+ frames of +game+ on the Super Nintendo, as [samples from the
  # blank's first word to the sound unit, the voices keyed] pairs. A wake is the writes from one
  # blank's first word to the next's, so a key-on written after the probe's frame ended is counted
  # with the wake that wrote it. Every word of one blank comes within a few lines, so a word more
  # than half a frame after the blank's first is the next blank's. A key-on more than a frame after
  # the last word is no wake's: the sound unit setting itself up at power-on.
  def wake_key_ons(game, frames:)
    # Built here, never from the test kit's cache: a build inside EffectWakeCost.passing_over is not the
    # one the cache would keep for the game.
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
    assert rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.flatten
      blanks = writes.select { |write| write.chip == :port && write.address == PORT_ZERO }
                     .chunk_while { |before, after| after.sample - before.sample < FRAME_SAMPLES / 2 }.map { |words| words.first.sample }
      keyed = writes.select { |write| write.chip == :dsp && write.address == KEY_ON && write.value.positive? }
      keyed.select { |write| write.sample >= blanks.first }
           .group_by { |write| blanks.select { |blank| blank <= write.sample }.max }
           .select { |blank, writes_keyed| writes_keyed.last.sample - blank < FRAME_SAMPLES }
           .map { |blank, writes_keyed| writes_keyed.map { |write| [write.sample - blank, write.value] } }
    end
  end

  def assert_key_ons_soon(wakes)
    latest = wakes.map { |keyed| keyed.map(&:first).max.to_i }
    assert_operator latest.max, :<=, KEY_ON_SAMPLES, "samples from each blank's first word to its last key-on: #{latest.inspect}"
  end
end
