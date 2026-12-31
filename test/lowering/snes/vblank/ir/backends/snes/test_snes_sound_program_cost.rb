# frozen_string_literal: true

require "test_helper"
require "recorded_row_games"
require "stringio"

# What the sound program (SNES::Runtime::SoundProgram) costs on the Super Nintendo, measured in bsnes.
#
# A retail driver runs on the SPC700 and hears the game only through the four mailboxes, so the
# main processor's share of the sound is a write of a few bytes to them for what the pass asked
# (fullsnes, "SNES APU Main CPU Communication Port"). The budget is the design's (sound on the sound
# program's own clock, section 4.3): at most one line a frame with nothing asked (the frame mark),
# and one more mailbox turn for each turn the pass's asks take. The asks of sixteen effects take one
# turn.
#
# On the sound unit, a note's key-on is written within 149 samples of its blank's first word, the
# latest the retail driver the design was measured against took. The program works out each
# voice's note before the rest of the wake (SoundProgram, "Voices first"), so the wait is the asks
# decided and the voices' work, not the walk; and a game is on the program only where that work at
# its dearest fits the budget (EffectWakeCost#key_on), whatever its effects ask at one wake.
class TestSNESSoundProgramCost < Minitest::Test
  include RecordedRowGames

  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  LINE_CLOCKS = 1364
  FRAME_CLOCKS = 262 * LINE_CLOCKS
  MARK_BUDGET = LINE_CLOCKS # the frame mark, with nothing asked
  TURN_BUDGET = LINE_CLOCKS # each mailbox turn of the asks, the sound unit answering at once
  KEY_ON_SAMPLES = 149
  KEY_ON = 0x4C
  PITCH_LOW = SNES::DSPWrites::PITCH_LOW
  PITCHED_SAMPLES = 3 # A voice's pitch, its other registers and its key-on, written one after another
  PORT_ZERO = 0x2140
  FRAME_SAMPLES = 533 # 32,000 samples a second over about 60 frames
  DSP_VOICES = 4          # The voices the program plays on: two squares, the wave and the noise
  SETTLED_FRAMES = 30     # Frames from power-on past the sound unit being sent its program
  EVERY_VOICE = [nil, nil, :sine, :noise].freeze # A part of each kind: two squares, the wave and the noise
  PHASE_MARK = SNES::Runtime::SoundProgram::PHASE_MARK
  MARK_SAMPLES = 10 / 32.0 # A phase mark's own two instructions, which each phase timed by them counts
  MARK_CYCLES = 10         # ...in the sound unit's cycles
  RET_CYCLES = 5           # A routine returning (fullsnes, "SPC700 Opcodes")
  LANE_TURNS_END = 3       # What ends the song's lanes' turns past the last, a branch not taken and a RET (fullsnes, "SPC700 Opcodes")
  EFFECT_TURNS_END = 5     # ...and a RET more where effects take turns
  # Shapes of recorded notes: climbing, falling and fading; full on its first frame; fading slowly; and the
  # sound chip's own.
  FALLING = { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.3 }.freeze
  FULL_AT_ONCE = VBlank::Audio::Envelope.new(attack: 255, decay: 0, sustain: 255, release: 230)
  SLOW = { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.6 }.freeze
  CHIP = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
  MOVED_AND_STILL = [true, false].freeze # A game moving the music volume every pass, and the same at one level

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
  # effect, eight of no group, eight in four groups, four of each, sixteen of no group, and eight of
  # each, two words sent in one turn.
  ASKED = { [1, 0] => 1, [8, 0] => 1, [0, 8] => 1, [4, 4] => 1, [16, 0] => 1, [8, 8] => 1 }.freeze

  def test_the_asks_cost_a_mailbox_turn_for_each_sixteen_effects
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

  # The dearest shapes, each played on the program whatever the bound says, its effects asked in one
  # pass and asked two passes apart, latest first, so the later notes of all of them fall on one
  # wake; and the same games held to the interpreter. Each shape is [effects, the kind of each part
  # (nil for a square), whether each part has a second note, whether the song has a second square,
  # which no effect takes].
  KEY_ON_SHAPES = {
    "two of three parts, over a note on a voice of their own" => [2, [nil, :sine, :noise], true, true],
    "eight of one part, over a note on a voice of their own" => [8, [nil], true, true],
    "one of four parts" => [1, [nil, nil, :sine, :noise], true, false],
    "nineteen of one part, a note each" => [19, [nil], false, false]
  }.freeze

  def test_a_key_on_comes_within_its_budget_for_the_dearest_shapes
    KEY_ON_SHAPES.each do |shape, (count, kinds, again, second)|
      effects = staggered(count, kinds, again: again)
      { "asked in one pass" => {}, "asked two passes apart" => effects.keys.each_with_index.to_h { |name, n| [name, 40 - (2 * n)] } }.each do |timing, asked_at|
        game = game_over_two_squares(effects, every: 80, second: second, asked_at: asked_at)
        measured = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 200) }.map { |keyed| keyed.map(&:first).max }.max

        assert_operator measured, :<=, KEY_ON_SAMPLES, "#{shape}, #{timing}: the latest key-on, in samples after its blank"
        SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(game.program(console: :snes), frames: 60) } if timing.end_with?("apart")
      end
    end
  end

  # Each shape at the bound's edge, as a game is built (no EffectWakeCost.passing_over): on the
  # program, every key-on within its budget, asked in one pass and, where they are asked seldom,
  # two passes apart, and one effect more does not fit. Each is [a maker of +count+ effects,
  # whether the song has a second square, how often they are asked].
  def test_the_dearest_shapes_the_bound_admits_key_every_note_within_the_budget
    edge_shapes.each do |shape, (make, second, every)|
      count = edge_of(make, second, every)
      timings = { "asked in one pass" => {} }
      timings["asked two passes apart"] = make.call(count).keys.each_with_index.to_h { |name, n| [name, 40 - (2 * n)] } if every == 80
      timings.each do |timing, asked_at|
        game = game_over_two_squares(make.call(count), every: every, second: second, asked_at: asked_at)
        latest = wake_key_ons(game, frames: 200).map { |keyed| keyed.map(&:first).max }.max

        assert_operator latest, :<=, KEY_ON_SAMPLES, "#{count} #{shape}, #{timing}: the latest key-on, in samples after its blank"
      end
      SNES::CheckedRun.new.run(game_over_two_squares(make.call(count), every: every, second: second).program(console: :snes), frames: 60)
    end
  end

  # The key-on's sum (EffectWakeCost#key_on) is never sooner than bsnes keys the latest note, for
  # each shape at its edge and at twice and three times that many effects, played on the program
  # whatever the bound says: every figure of the sum is at least what the program spends there.
  # The sum is of a wake that starts at its blank, and a wake before that ran past its frame
  # starts the next late, so a count is held to it only where bsnes ends every wake in its frame
  # (SNES::HeadlessRun#wakes_ended_late). The edge always does.
  def test_the_key_on_sum_is_never_sooner_than_bsnes_keys_the_note
    edge_shapes.each do |shape, (make, second, every)|
      edge = edge_of(make, second, every)
      held = [edge, 2 * edge, 3 * edge].select do |count|
        game = game_over_two_squares(make.call(count), every: every, second: second)
        program = game.program(console: :snes)
        next false unless SNES::EffectWakeCost.passing_over { SNES::HeadlessRun.new.run(program, frames: 120) }.wakes_ended_late.zero?

        latest = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 120) }.map { |keyed| keyed.map(&:first).max }.max
        bound = SNES::EffectWakeCost.from_program(program).key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
        assert_operator latest, :<=, bound, "#{count} #{shape}: bsnes's latest key-on against the sum's, in samples"
        true
      end

      assert_includes held, edge, "#{shape}: the edge's wakes end in their frames"
    end
  end

  # Thirty-two effects of no group (test_snes_effect_asks.rb, which holds them to the
  # interpreter), every one asked in one pass; eight effects each of a group of its own over a
  # song of two squares, cut off and asked again while they sound; forty, twenty of no group
  # and twenty in five groups (test_snes_effect_asks.rb), every one asked in one pass and each
  # group's pending one cut off; and thirty-two of two notes over a song of two squares, every one
  # asked in one pass, each second note a frame or two after the one before's: the bound admits
  # each, and played as built every key-on is within its budget and every wake ends in its frame,
  # as the program's work before a key-on does not grow with the effects it passes over, a turn
  # of the mailboxes takes two words of asks, a word of asks is decided in a few table reads, a
  # start in the walk is a few instructions and a log entry, and a later step the voices' work did
  # not look at is read past whole.
  def test_a_big_game_asking_every_effect_at_once_fits_and_keys_within_the_budget
    plain = (0...32).to_h { |n| [:"e#{n}", one(:C5)] }
    own = (0...8).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n}", priority: 1, length: 30)] }
    grouped = (0...20).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n % 5}", priority: 1 + (n / 5), length: 12)] }
    forty = (0...20).to_h { |n| [:"e#{n}", one(:C5)] }.merge(grouped)
    { "thirty-two of no group" => asking(plain, plain.keys, every: 6),
      "eight of groups of their own, cut off" => game_over_two_squares(own, every: 12),
      "forty, twenty in five groups, cut off" => asking(forty, forty.keys.grep(/\Ae/) + grouped.keys + grouped.keys.reverse, every: 6),
      "thirty-two of two notes, staggered" => game_over_two_squares(staggered(32, [nil]), every: 40) }.each do |named, game|
      program = game.program(console: :snes)
      assert_predicate SNES::EffectWakeCost.from_program(program), :fits?, named
      wakes = wake_key_ons(game, frames: 60)

      refute_empty wakes
      latest = wakes.map { |keyed| keyed.map(&:first).max }.max
      assert_operator latest, :<=, KEY_ON_SAMPLES, "#{named}: the latest key-on, in samples after its blank"
      SNES::CheckedRun.new.run(program, frames: 60)
    end
  end

  # Each word and each group of asks decided at a mark, timed in bsnes by the program's phase marks
  # (SoundProgram::PHASES), comes within its terms of the key-on's sum (EffectWakeCost): the two
  # turns of the mailboxes four words of asks take before the mark (KEY_MARK and KEY_TURN), a word
  # of asks of no group (KEY_DECIDE_WORD and KEY_FREE_WORD), and one whose effects play first on
  # different voices (KEY_FREE_WORD_MIXED), a group asked and its pending one cut off in its word
  # (KEY_DECIDE_GROUP and KEY_CUT_IN_WORD) or in another (KEY_CUT), and in a game whose effects of
  # a group play first on different voices (KEY_GROUP_VOICES) or whose pending one plays on
  # several (KEY_CUT_PARTS), and every ask of the mark (KEY_DECIDE, and KEY_GROUP_WORD for a word
  # of asks of a group). Played on the program whatever the bound says.
  def test_each_word_and_group_of_asks_is_decided_within_its_terms
    cost = SNES::EffectWakeCost
    plain = (0...32).to_h { |n| [:"e#{n}", one(:C5)] }
    free_word = cost::KEY_DECIDE_WORD + cost::KEY_FREE_WORD
    wake = decide_wake(asking(plain, plain.keys, every: 6))
    words = spans(wake, :word_deciding, %i[word_deciding]) # each but the last, which ends the deciding too
    assert_equal 3, words.size, "four words of asks"
    words.each { |took| assert_operator took, :<=, free_word, "a word of asks of no group, in cycles" }
    assert_operator decide_cycles(wake), :<=, cost::KEY_DECIDE + (4 * free_word), "the asks decided, in cycles"
    assert_operator (wake[:deciding] * cost::CYCLES_A_SAMPLE) - MARK_CYCLES, :<=, cost::KEY_MARK + (2 * cost::KEY_TURN),
                    "from the blank's first word to the mark, the four words of asks in two turns, in cycles"
    # The deciding begun and ended, each word aside: the last word as dear as the others, as its
    # span runs on to the deciding's end.
    every_word = words.sum + words.max
    assert_operator decide_cycles(wake) - every_word, :<=, cost::KEY_DECIDE, "the deciding begun and ended, every word aside, in cycles"

    # Each word's effects of no group play first on the two squares, the wave and the noise by turns.
    kinds = [nil, :sine, :noise, nil]
    voiced = ->(n, **settings) { Score.new(tempo: 150, **settings, parts: [Score::Part.new(plays: kinds[n % 4], notes: [Score::Note.new(at: 0, key: :C4)])]) }
    mixed = (0...32).to_h { |n| [:"e#{n}", voiced.call(n)] }
    wake = decide_wake(asking(mixed, mixed.keys, every: 6))
    spans(wake, :word_deciding, %i[word_deciding]).each do |took|
      assert_operator took, :<=, free_word + cost::KEY_FREE_WORD_MIXED, "a word of asks of no group playing first on different voices, in cycles"
    end

    own = (0...8).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n}", priority: 1, length: 30)] }
    in_word = cost::KEY_DECIDE_GROUP + cost::KEY_CUT_IN_WORD
    wake = decide_wake(game_over_two_squares(own, every: 12))
    groups = spans(wake, :group_deciding, %i[group_deciding])
    assert_equal 7, groups.size, "eight groups, each cut off"
    groups.each { |took| assert_operator took, :<=, in_word, "a group asked and its pending one cut off in its word, in cycles" }
    assert_operator decide_cycles(wake), :<=, cost::KEY_DECIDE + cost::KEY_DECIDE_WORD + cost::KEY_GROUP_WORD + (8 * in_word),
                    "the asks decided, in cycles"

    # The same, the groups' effects playing on different voices by turns.
    differing = (0...8).to_h { |n| [:"g#{n}", voiced.call(n, group: :"grp#{n}", priority: 1, length: 30)] }
    spans(decide_wake(game_over_two_squares(differing, every: 12)), :group_deciding, %i[group_deciding]).each do |took|
      assert_operator took, :<=, in_word + cost::KEY_GROUP_VOICES, "a group of differing voices asked and its pending one cut off in its word, in cycles"
    end

    # A group whose effects are ranked either side of eight of no group, so a word apart: the
    # higher asked while the lower sounds cuts it off in the other word.
    apart = { high: one(:E5, group: :pair, priority: 2, length: 6) }
    8.times { |n| apart[:"e#{n}"] = one(:C5, priority: 1) }
    apart[:low] = one(:G5, group: :pair, priority: 0, length: 30)
    wake = decide_wake(game_over_two_squares(apart, every: 12, asked_at: { low: 3, high: 6 }.merge((0...8).to_h { |n| [:"e#{n}", 9] })), :high)
    cut = spans(wake, :group_deciding, %i[decided])
    assert_equal 1, cut.size, "the higher asked"
    assert_operator cut.first, :<=, cost::KEY_DECIDE_GROUP + cost::KEY_CUT + cost::KEY_GROUP_WORD,
                    "a group asked and its pending one cut off in another word, with its word's end, in cycles"

    # The same two ways, each effect of a group playing on two squares, and on every voice.
    SEVERAL_PARTS.each do |named, kinds|
      spans(decide_wake(several_parts_cut_game(kinds)), :group_deciding, %i[group_deciding]).each do |took|
        assert_operator took, :<=, in_word + cost::KEY_CUT_PARTS, "a group of #{named} asked and its pending one cut off in its word, in cycles"
      end
      cut = spans(decide_wake(several_parts_cut_game(kinds, apart: true), :high), :group_deciding, %i[decided])
      assert_operator cut.first, :<=, cost::KEY_DECIDE_GROUP + cost::KEY_CUT + cost::KEY_CUT_PARTS + cost::KEY_GROUP_WORD,
                      "a group of #{named} asked and its pending one cut off in another word, with its word's end, in cycles"
    end
  end

  # Effects of groups cut off, played as built against the interpreter (SNES::CheckedRun): six
  # sounding but holding no voice (#cut_holding_nothing_game), and effects of several voices cut off
  # in their word and in another (#several_parts_cut_game). Played on the program whatever the
  # bound says.
  def test_effects_cut_off_agree_with_the_interpreter
    games = [cut_holding_nothing_game(6)] + SEVERAL_PARTS.values.flat_map { |kinds| [several_parts_cut_game(kinds), several_parts_cut_game(kinds, apart: true)] }
    games.each { |game| SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(game.program(console: :snes), frames: 100) } }
  end

  # Each effect started in the wake after its voices are written, timed in bsnes from one effect's
  # walk to the next's (SoundProgram::PHASES), comes within its terms of the wake's sum
  # (EffectWakeCost): of no group, every effect walked by while its asks are reached (WALK and
  # WALK_ASKS) and each word's first taking them (WALK_WORD), started with its first step passed
  # over (START_FREE), and the one start whose note is heard, its step looked at (EVENT and HEARD);
  # where its end or its next note is on its second frame, marked due as it starts (DUE); and of a
  # group, started (START), or cut off and started again (ENDED), the voice let go of where one is
  # heard (RELEASE). Walked by with no ask of no group to reach, counting its frames off, an effect
  # costs WALK alone. Played on the program whatever the bound says.
  def test_each_effect_started_comes_within_its_terms
    cost = SNES::EffectWakeCost
    reaching = cost::WALK + cost::WALK_ASKS
    plain = (0...32).to_h { |n| [:"e#{n}", one(:C5)] }
    walks = walk_wakes(asking(plain, plain.keys, every: 6))
    started = walks.max_by(&:sum)
    assert_equal 32, started.size, "every effect walked"
    words, others = started.each_with_index.partition { |_, number| (number % 8).zero? }.map { |pairs| pairs.map(&:first) }
    assert_operator others.max, :<=, reaching + cost::START_FREE, "an effect started, its first step passed over, in cycles"
    assert_operator words.drop(1).max, :<=, reaching + cost::WALK_WORD + cost::START_FREE, "a word's first effect started, in cycles"
    assert_operator started.first, :<=, reaching + cost::WALK_WORD + cost::START_FREE + cost::EVENT + cost::HEARD, "the start heard, in cycles"
    assert_operator walks.min_by(&:sum).max, :<=, cost::WALK, "an effect walked by, its frames counted off, in cycles"
    # Forty-eight sounding, the last asked: every other counts its frames off as the ask is reached,
    # and each of six words' first takes the word's asks, which all six together are held to, each
    # against the effect after it.
    counting = walk_wakes(game_over_two_squares(staggered(48, [nil]), every: 40, asked_at: { e47: 3 })).select { |spans| spans[47] > cost::WALK + cost::WALK_ASKS }
    refute_empty counting, "a wake starting the last effect, the others counting their frames off"
    assert_operator counting.map { |spans| spans[1..6].max }.max, :<=, reaching, "an effect walked by as an ask is reached, its frames counted off, in cycles"
    assert_operator counting.map(&:first).max, :<=, reaching + cost::WALK_WORD, "a word's first effect walked by as an ask is reached, in cycles"
    words = counting.map { |spans| (0...6).sum { |word| spans[word * 8] - spans[(word * 8) + 1] } }
    assert_operator words.max, :<=, 6 * cost::WALK_WORD, "six words' asks taken as their first effects are walked by, in cycles"

    # Effects whose end, or next note, is on their second frame: each start marks it due for the
    # next wake (DUE), and the one heard pays its note on top (EVENT and HEARD).
    two = Score.new(tempo: 150, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5), Score::Note.new(at: 1, key: :E5)])])
    { "of one frame" => one(:C5, length: 1), "of two notes a frame apart" => two }.each do |named, effect|
      due = (0...32).to_h { |n| [:"e#{n}", effect] }
      started = walk_wakes(asking(due, due.keys, every: 6)).max_by(&:sum)
      assert_operator started.drop(1).max, :<=, reaching + cost::WALK_WORD + cost::START_FREE + cost::DUE, "an effect #{named} started, due at the next wake, in cycles"
      assert_operator started.first - started.drop(1).max, :<=, cost::EVENT + cost::HEARD, "an effect #{named}: the start heard, in cycles more"
    end

    once = (0...8).to_h { |n| [:"g#{n}", one(:C4, group: :"grp#{n}", priority: 1, length: 10)] }
    started = walk_wakes(game_over_two_squares(once, every: 80), frames: 120).max_by(&:sum)
    assert_operator started.drop(1).max, :<=, cost::WALK + cost::START, "an effect of a group started, in cycles"
    assert_operator started.first, :<=, cost::WALK + cost::START + cost::EVENT + cost::HEARD, "an effect of a group started and heard, in cycles"

    own = (0...8).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n}", priority: 1, length: 30)] }
    cut = walk_wakes(game_over_two_squares(own, every: 12)).max_by(&:sum).sort
    assert_operator cut[-2], :<=, cost::WALK + cost::START + cost::ENDED, "an effect cut off and started again, in cycles"
    assert_operator cut.last, :<=, cost::WALK + cost::START + cost::ENDED + cost::RELEASE + cost::EVENT + cost::HEARD,
                    "the one heard and the voice let go of, in cycles"
  end

  # Each frame of an effect after its first, timed as above, comes within its terms: its frames
  # counted down to its next step and marked due (DUE), that step played where the voices' work did
  # not look at it, read past whole (STEP), and where it did, its note heard (EVENT and HEARD); its
  # frames counted down to its end and marked due, the voices it holds found (DUE_HELD); and its end
  # (ENDED), the voice it holds let go of (RELEASE), of no group and of a group. Thirty-two effects
  # of two notes, asked two passes apart, latest first, so every second note falls on one wake and
  # every end ten frames later; and eight of a group each, of one note ten frames long, asked at
  # once. No ask of no group is reached at any of these wakes. Played whatever the bound says.
  def test_each_later_frame_of_an_effect_comes_within_its_terms
    cost = SNES::EffectWakeCost
    second = ->(n) { 6 + (2 * n) }
    two_notes = (0...32).to_h do |n|
      [:"e#{n}", Score.new(tempo: 150, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: second.call(n)), Score::Note.new(at: second.call(n), key: :C4, length: 10)])])]
    end
    walks = walk_wakes(game_over_two_squares(two_notes, every: 80, asked_at: two_notes.keys.each_with_index.to_h { |name, n| [name, 70 - (2 * n)] }), frames: 130)
    stepped = walks.index(walks.max_by(&:sum))
    { "counted down to its next step and marked due" => [stepped - 1, cost::WALK + cost::DUE, cost::WALK + cost::DUE],
      "at a step not looked at, and the one heard" => [stepped, cost::WALK + cost::STEP, cost::WALK + cost::STEP + cost::EVENT + cost::HEARD],
      "counted down to its end and marked due, the voice it holds found" => [stepped + 9, cost::WALK + cost::DUE, cost::WALK + cost::DUE + cost::DUE_HELD],
      "at its end, and the one letting its voice go" => [stepped + 10, cost::WALK + cost::ENDED, cost::WALK + cost::ENDED + cost::RELEASE] }.each do |frame, (wake, each, first)|
      spans = walks.fetch(wake)
      assert_operator spans.min, :>, cost::WALK, "every effect #{frame} at that wake"
      assert_operator spans.drop(1).max, :<=, each, "an effect #{frame}, in cycles"
      assert_operator spans.first, :<=, first, "the first effect #{frame}, in cycles"
    end

    # Of a group, over a song of two squares and over one of every voice, which the voice let go
    # of is found among.
    once = (0...8).to_h { |n| [:"g#{n}", one(:C4, group: :"grp#{n}", priority: 1, length: 10)] }
    { "two squares" => [game_over_two_squares(once, every: 80), 120, 0],
      "every voice" => [switching_songs(EVERY_VOICE, once), 80, 0],
      "every voice, stepping" => [switching_songs(EVERY_VOICE, once, steps: true), 80, cost::RELEASE_STEPS] }.each do |song, (game, frames, stepping)|
      walks = walk_wakes(game, frames: frames)
      ended = walks.fetch(walks.index(walks.max_by(&:sum)) + 10)
      assert_operator ended.min, :>, cost::WALK, "over #{song}: every effect of a group at its end at that wake"
      assert_operator ended.drop(1).max, :<=, cost::WALK + cost::ENDED, "over #{song}: an effect of a group at its end, in cycles"
      assert_operator ended.first, :<=, cost::WALK + cost::ENDED + cost::RELEASE + stepping,
                      "over #{song}: an effect of a group at its end, letting its voice go, in cycles"
    end

    # With no song to play, its frame is begun and ended alone (SONG).
    quiet = wake_phases(quiet_game({ e0: one(:C5, length: 1) }, every: 9), frames: 60)
    song = quiet.filter_map { |wake| wake[:effects_walked] && ((wake[:walked] - wake[:effects_walked] - MARK_SAMPLES) * cost::CYCLES_A_SAMPLE) }.max
    assert_operator song, :<=, cost::SONG, "the song's frame with no song, in cycles"
  end

  # The whole wake at the bound's edge, for one-note effects asked at once: of a long note, under a
  # song switched on the same wake, forty-one fit a frame and forty-two do not; of a note one
  # frame long, with no song, whose starts each mark the effect due for the next wake (DUE),
  # thirty-two fit and thirty-three do not, and forty-four and forty-eight, whose wakes bsnes
  # ends late, are refused. Each edge, played as built, keeps every wake inside its frame (a
  # checked run fails on one that is not, CheckedRun#late_moments_difference) and every key-on
  # within its budget.
  def test_the_effects_bound_refuses_one_effect_past_its_edge
    long = ->(count) { game_over_two_squares(staggered(count, [nil], again: false), every: 80, second: false) }
    short = ->(count) { quiet_game((0...count).to_h { |n| [:"e#{n}", one(:C5, length: 1)] }, every: 80) }
    { long => [41, []], short => [32, [44, 48]] }.each do |game, (edge, refused)|
      fits = ->(count) { SNES::EffectWakeCost.from_program(game.call(count).program(console: :snes)).fits? }

      assert fits.call(edge), "#{edge} fit"
      ([edge + 1] + refused).each { |count| refute fits.call(count), "#{count} do not fit" }
      SNES::CheckedRun.new.run(game.call(edge).program(console: :snes), frames: 100)
      latest = wake_key_ons(game.call(edge), frames: 200).map { |keyed| keyed.map(&:first).max }.max
      assert_operator latest, :<=, KEY_ON_SAMPLES
    end
  end

  # The shapes each phase of the wake after the key-on is held to: [the song's parts' kinds (nil for
  # a square), the kinds of the parts of an effect asked as it switches (none for no effect),
  # whether the game sets the music volume, whether every note wobbles and steps its shape, and
  # where given how the first square's notes slide (#switching_songs' +slides+), and whether the other
  # song's notes are two frames long (+apart+), so a note is in its second frame when a wake steps it].
  WAKE_SHAPES = {
    "one square" => [[nil], nil, false, false],
    "one square, stepping" => [[nil], nil, false, true],
    "one square, stepping, at a music volume" => [[nil], nil, true, true],
    "noise" => [[:noise], nil, false, false],
    "every voice" => [EVERY_VOICE, nil, false, false],
    "every voice, at a music volume" => [EVERY_VOICE, nil, true, false],
    "every voice, stepping" => [EVERY_VOICE, nil, false, true],
    "every voice, stepping, at a music volume" => [EVERY_VOICE, nil, true, true],
    "every voice, stepping, a four-part effect" => [EVERY_VOICE, EVERY_VOICE, false, true],
    "every voice, stepping, in notes of two frames" => [EVERY_VOICE, nil, false, true, false, true],
    "every voice, stepping, in notes of two frames, at a music volume" => [EVERY_VOICE, nil, true, true, false, true],
    "one square sliding every other note, at a music volume" => [[nil], nil, true, false, :every_other]
  }.freeze

  # Each phase of the wake after its voices are written, timed in bsnes by the program's phase
  # marks (SoundProgram::PHASES), comes within its part of the wake's sum (EffectWakeCost#wake_parts):
  # the switch's log entries, written after every voice so a key-on waits on neither, the walk
  # (every effect and the song's frame), the voices' wobbles and shapes stepped, and the parts due
  # next read ahead; and the wake's end within the whole sum. The
  # songs have two notes a part, so each part turns back to its start every other note, the
  # read-ahead's dearest, and are switched every thirty passes. Played on the program whatever the
  # bound says.
  def test_each_phase_of_the_wake_comes_within_its_part_of_the_sum
    WAKE_SHAPES.each do |shape, (kinds, effect, levels, steps, slides, apart)|
      effects = effect ? staggered(1, effect, again: false) : {}
      game = switching_songs(kinds, effects, levels: levels, notes: 2, steps: steps, slides: slides || false, apart: apart || false)
      parts = SNES::EffectWakeCost.from_program(game.program(console: :snes)).wake_parts.map { |cycles| cycles / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f }
      wakes = wake_phases(game, frames: 130)
      switches = wakes.select { |wake| wake[:switch_logged] }
      refute_empty switches, "#{shape}: a wake switches songs"
      switches.each { |wake| assert_operator wake[:switch_logged], :>, wake[:voices_written], "#{shape}: the switch logged after every voice is written" }
      phases = {
        "the switch logged" => [1, ->(wake) { wake[:switch_logged] && (wake[:switch_logged] - wake[:voices_written]) }],
        "the walk" => [2, ->(wake) { wake[:walked] - (wake[:switch_logged] || wake[:voices_written]) - (marks_inside(wake, wake[:switch_logged] ? :switch_logged : :voices_written, :walked) * MARK_SAMPLES) }],
        "the voices stepped" => [3, ->(wake) { wake[:reading_ahead] - wake[:walked] }],
        "the read-ahead" => [4, ->(wake) { wake[:wake_ended] - wake[:reading_ahead] }]
      }
      phases.each do |phase, (column, took)|
        latest = wakes.filter_map { |wake| took.call(wake) }.max - MARK_SAMPLES
        assert_operator latest, :<=, parts[column], "#{shape}: #{phase}, in samples, against its part of the sum"
      end
      assert_operator wakes.map { |wake| wake[:wake_ended] }.max, :<=, parts.sum, "#{shape}: the wake's end against the sum"
    end
  end

  # A wave or noise note that names a volume at a music volume
  # (EffectWakeCost::SONG_PART_NOTE_VOLUME, READ_AHEAD_NOTE_VOLUME and READ_AHEAD_NAMED_VOLUME),
  # which the program plays on a driver's timer: the walk and the read-ahead come within their parts
  # of the sum, the songs as in the test above. A drum alone is the tightest, its read-ahead all
  # commands.
  def test_notes_naming_their_volumes_keep_each_phase_within_its_part_of_the_sum
    { "a drum" => [:noise], "every voice" => EVERY_VOICE }.each do |shape, kinds|
      game = switching_songs(kinds, {}, levels: true, notes: 2, volumes: true)
      parts = SNES::EffectWakeCost.from_program(game.program(console: :snes)).wake_parts.map { |cycles| cycles / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f }
      wakes = timer_wake_phases(game, frames: 130)
      walk = wakes.map { |wake| wake[:walked] - (wake[:switch_logged] || wake[:voices_written]) - (marks_inside(wake, wake[:switch_logged] ? :switch_logged : :voices_written, :walked) * MARK_SAMPLES) }.max
      read = wakes.map { |wake| wake[:wake_ended] - wake[:reading_ahead] }.max

      assert_operator walk - MARK_SAMPLES, :<=, parts[2], "#{shape}: the walk, in samples, against its part of the sum"
      assert_operator read - MARK_SAMPLES, :<=, parts[4], "#{shape}: the read-ahead, in samples, against its part of the sum"
    end
  end

  # Parts that pan at a music volume (EffectWakeCost::KEY_WRITE_SIDES_KEPT, SONG_PART_LEVEL_SIDES
  # and SWELL_STEP_VOICE_SIDES), which the program plays on a driver's timer: every voice's note
  # held or swelling under a music volume that moves every pass, so the held notes are written again
  # and the swelling ones struck. What each phase of a wake takes more than the same game whose
  # parts are heard from both speakers is within what the sum adds for them. A wake's walk is
  # dearest where the first square holds its note while the others strike swelling ones: its held
  # note is written again, and theirs taken up, both out of SONG_PART_LEVEL_SIDES a part.
  def test_pans_at_a_music_volume_cost_at_most_their_terms
    [false, true, :beside_a_held_note].each do |swells|
      plain, panned = [false, true].map { |pans| panned_volumes_game(swells: swells, pans: pans) }
      assert SNES::Lowering::Sound.sound_program?(panned.program(console: :snes))
      terms = [plain, panned].map { |game| SNES::EffectWakeCost.from_program(game.program(console: :snes)).wake_parts }.transpose.map { |without, with| with - without }
      without, with = [plain, panned].map { |game| timer_wake_spans(game, frames: 130) }
      { keyed: 0, walk: 2, stepped: 3 }.each do |phase, part|
        more = without.zip(with).map { |one, other| other.fetch(phase) - one.fetch(phase) }.max
        # Each span is read in whole samples, so a difference can read a sample over.
        assert_operator (more - 1) * SNES::EffectWakeCost::CYCLES_A_SAMPLE, :<=, terms[part],
                        "swells #{swells}: #{phase}, in cycles, against the terms the sum adds for pans"
      end
    end
  end

  # Each wake's voices written, walk and steps, in samples.
  # Every pass, a stop of a recording that never plays, a stop of the one that does and eight plays
  # of it, beside a one-note song.
  private def plays_game(rate: Rational(8000, 133))
    tune = Score.new(tempo: 100, length: 16, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 8)])])
    VBlank.game("PLAYS", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: rate
      long = sample(:long, pcm: [60, -60] * 4000, rate: 8000, note: :C4)
      other = sample(:other, pcm: [20, -20] * 2000, rate: 8000, note: :C4)
      music = songs(:music, [tune])
      game_loop do
        music.play 0
        other.stop
        long.stop
        8.times { long.play }
      end
    end
  end

  private def timer_wake_spans(game, frames:)
    timer_wake_phases(game, frames: frames).map do |wake|
      { keyed: wake[:voices_written],
        walk: wake[:walked] - wake[:voices_written] - (marks_inside(wake, :voices_written, :walked) * MARK_SAMPLES),
        stepped: wake[:reading_ahead] - wake[:walked] - (marks_inside(wake, :walked, :reading_ahead) * MARK_SAMPLES) }
    end
  end

  private def panned_volumes_game(swells:, pans: true)
    VBlank.game("PANNED COST", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: Rational(8000, 133)
      song :tune do
        tempo 900
        [nil, nil, :sine, :noise].each_with_index do |plays, n|
          voice(:"part#{n}", plays: plays) do
            pan(n.even? ? :left : :right) if pans
            said = swells && plays != :sine ? { swell: :slow } : {}
            if swells == :beside_a_held_note # the first square holds its note while the others strike theirs
              8.times { |i| note(%i[C5 E5][i % 2], n.zero? ? :whole : :quarter, **(n.zero? ? {} : said)) }
            else
              8.times { |i| note(%i[C5 E5][i % 2], :whole, **said) }
            end
          end
        end
      end
      play_song :tune
      n = 0
      game_loop do
        n += 1
        music_volume(n.odd? ? 40 : 90)
      end
    end
  end

  # The voices' wobbles and shapes stepped at the wake's end (EffectWakeCost::STEPS) cost what the term
  # says at their dearest: every part of a song of every voice wobbling and stepping its shape, both
  # squares and the wave turning, each logging a step every wake, and both squares logging their shape
  # (a note of one frame has no shape step to log, so the song's notes are two frames long). Held to the term from both sides, so a
  # term set to nought or to nine tenths of itself fails here, whatever else the sum holds.
  def test_the_voices_stepped_cost_their_term_at_the_dearest
    game = switching_songs(EVERY_VOICE, {}, notes: 2, steps: true, apart: true)
    stepped = wake_phases(game, frames: 130).map { |wake| ((wake[:reading_ahead] - wake[:walked] - MARK_SAMPLES) * SNES::EffectWakeCost::CYCLES_A_SAMPLE) }.max

    assert_term stepped, SNES::EffectWakeCost::STEPS, "the voices' wobbles and shapes stepped"
  end

  # Each event of a step the voices' work looked at that loses its voice (EffectWakeCost::EVENT) costs
  # what the term says in the walk: a song's two squares held by a long effect, then an effect of the
  # wave and one square, two squares and the wave, asked over it every three passes. The one that
  # loses its square costs the term more than the one that does not, each square more.
  def test_each_event_of_a_looked_at_step_losing_its_voice_costs_its_term
    started = [[:sine], [nil, :sine], [nil, nil, :sine]].map do |kinds|
      walk_wakes(held_voices_game(held: [nil, nil], asked: kinds), frames: 100).map { |spans| spans[1] }.max
    end

    assert_term started[1] - started[0], SNES::EffectWakeCost::EVENT, "an event losing its voice, the first square"
    assert_term started[2] - started[1], SNES::EffectWakeCost::EVENT, "an event losing its voice, the second square"
  end

  # The shapes each phase of the key-on is held to: [the song's parts' kinds (nil for a square), the
  # effects asked as it switches (sets of them, each how many and their parts' kinds), whether the
  # game sets the music volume, whether every note wobbles and steps its shape, whether the song is
  # held a while after each switch].
  KEY_ON_PHASE_SHAPES = {
    "one square" => [[nil], [], false, false, false],
    "one square, at a music volume" => [[nil], [], true, false, false],
    "one square, stepping" => [[nil], [], false, true, false],
    "every voice" => [EVERY_VOICE, [], false, false, false],
    "every voice, at a music volume" => [EVERY_VOICE, [], true, false, false],
    "every voice, at a music volume, held a while" => [EVERY_VOICE, [], true, false, true],
    "every voice, stepping" => [EVERY_VOICE, [], false, true, false],
    "every voice, stepping, at a music volume" => [EVERY_VOICE, [], true, true, false],
    "every voice, a one-note effect" => [EVERY_VOICE, [[1, [nil]]], false, false, false],
    "every voice, a four-part effect" => [EVERY_VOICE, [[1, EVERY_VOICE]], false, false, false],
    "every voice, four one-note effects and a four-part effect" => [EVERY_VOICE, [[4, [nil]], [1, EVERY_VOICE]], false, false, false]
  }.freeze

  # Each phase of the key-on, timed in bsnes by the program's phase marks (SoundProgram::PHASES),
  # comes within its part of the key-on's sum (EffectWakeCost#key_on_parts): from the blank's first
  # word to the wake, the asks decided, a switch to a song, the voices' work begun (the hold looked
  # at, the read-ahead's parts taken up), the effects looked at and the song's parts claimed, and
  # every voice written. The second song differs from the first in every byte of its opening, and
  # they are switched every thirty passes. Played on the program whatever the bound says.
  def test_each_phase_of_the_key_on_comes_within_its_part_of_the_sum
    KEY_ON_PHASE_SHAPES.each do |shape, (kinds, asked, levels, steps, holds)|
      effects = asked.each_with_index.map { |(count, parts), set| staggered(count, parts, again: false).transform_keys { |name| :"set#{set}_#{name}" } }.reduce({}, :merge)
      game = switching_songs(kinds, effects, levels: levels, steps: steps, apart: true, holds: holds)
      parts = SNES::EffectWakeCost.from_program(game.program(console: :snes)).key_on_parts.map { |cycles| cycles / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f }
      wakes = wake_phases(game, frames: 130)
      refute_empty wakes.select { |wake| wake[:switching] }, "#{shape}: a wake switches songs"
      switch = ->(wake) { wake[:switching] ? wake[:voices_planning] - wake[:switching] : 0 }
      # [its column, how long it took, the marks it counts]
      phases = {
        "the mark" => [0, ->(wake) { wake[:deciding] }, 1],
        "the asks decided" => [1, ->(wake) { wake[:decided] - wake[:deciding] - (marks_inside(wake, :deciding, :decided) * MARK_SAMPLES) }, 1],
        "the switch" => [2, ->(wake) { wake[:switching] && switch.call(wake) }, 1],
        "the voices' work begun" => [3, ->(wake) { wake[:voices_begun] - wake[:decided] - switch.call(wake) }, 2],
        "the looks and the song's claims" => [4, ->(wake) { wake[:looks_done] - wake[:voices_begun] - (marks_inside(wake, :voices_begun, :looks_done) * MARK_SAMPLES) }, 1],
        "the voices written" => [5, ->(wake) { wake[:voices_written] - wake[:looks_done] }, 1]
      }
      phases.each do |phase, (column, took, marks)|
        latest = wakes.filter_map { |wake| took.call(wake) }.max - (marks * MARK_SAMPLES)
        assert_operator latest, :<=, parts[column], "#{shape}: #{phase}, in samples, against its part of the sum"
      end
    end
  end

  # The shapes each weigh, look and claim of the voices' work is held to: [the effects asked as the
  # song of every voice switches, and what each kind of span may take at most, each a list of
  # EffectWakeCost's terms summed]. Each effect plays on its own and ends, so the walk's weighs, its
  # looks at a step and at an end, its voices let go of and the song's claims are each timed
  # against the terms for that effect. Under :looks the looks of the switch's wake, in order.
  private def look_shapes
    cost = SNES::EffectWakeCost
    claim = cost::KEY_SONG + (4 * cost::KEY_SONG_CLAIM)
    later = { e0: Score.new(tempo: 150, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 2), Score::Note.new(at: 3, key: :D4, length: 2)])]) }
    {
      "a one-note effect" => [staggered(1, [nil], again: false),
                              { weighed: cost::KEY_WEIGH + cost::KEY_WEIGH_VOICE, looks: [cost::KEY_LOOK + cost::KEY_LOOK_EVENT],
                                ended: cost::KEY_LOOK + cost::KEY_LOOK_DUE, released: cost::KEY_RELEASE + cost::KEY_RELEASE_VOICE,
                                switch_song: cost::KEY_SONG + (3 * cost::KEY_SONG_CLAIM) + cost::KEY_SONG_PASSED, song: claim }],
      "a two-part effect" => [staggered(1, [nil, nil], again: false),
                              { weighed: cost::KEY_WEIGH + (2 * cost::KEY_WEIGH_VOICE), looks: [cost::KEY_LOOK + (2 * cost::KEY_LOOK_EVENT)],
                                ended: cost::KEY_LOOK + cost::KEY_LOOK_DUE, released: cost::KEY_RELEASE + (2 * cost::KEY_RELEASE_VOICE),
                                switch_song: cost::KEY_SONG + (2 * cost::KEY_SONG_CLAIM) + (2 * cost::KEY_SONG_PASSED), song: claim }],
      "a three-part effect" => [staggered(1, [nil, nil, :sine], again: false),
                                { weighed: cost::KEY_WEIGH + (3 * cost::KEY_WEIGH_VOICE), looks: [cost::KEY_LOOK + (3 * cost::KEY_LOOK_EVENT)],
                                  ended: cost::KEY_LOOK + cost::KEY_LOOK_DUE, released: cost::KEY_RELEASE + (3 * cost::KEY_RELEASE_VOICE),
                                  switch_song: cost::KEY_SONG + cost::KEY_SONG_CLAIM + (3 * cost::KEY_SONG_PASSED), song: claim }],
      "a four-part effect" => [staggered(1, EVERY_VOICE, again: false),
                               { weighed: cost::KEY_WEIGH + (4 * cost::KEY_WEIGH_VOICE), looks: [cost::KEY_LOOK + (4 * cost::KEY_LOOK_EVENT)],
                                 ended: cost::KEY_LOOK + cost::KEY_LOOK_DUE, released: cost::KEY_RELEASE + (4 * cost::KEY_RELEASE_VOICE), song: claim }],
      "a one-note effect and a four-part one on its voice" =>
        [staggered(1, [nil], again: false).merge(staggered(1, EVERY_VOICE, again: false).transform_keys { |name| :"four_#{name}" }),
         { weighed: cost::KEY_WEIGH + (4 * cost::KEY_WEIGH_VOICE),
           looks: [cost::KEY_LOOK + cost::KEY_LOOK_EVENT, cost::KEY_LOOK + (3 * cost::KEY_LOOK_EVENT) + cost::KEY_LOOK_LOST],
           ended: cost::KEY_LOOK + cost::KEY_LOOK_DUE, released: cost::KEY_RELEASE + (4 * cost::KEY_RELEASE_VOICE), song: claim }],
      "a one-note effect with a later note" => [later, { weighed: cost::KEY_WEIGH + cost::KEY_WEIGH_VOICE,
                                                         looks: [cost::KEY_LOOK + cost::KEY_LOOK_EVENT],
                                                         stepped: cost::KEY_LOOK + cost::KEY_LOOK_DUE + cost::KEY_LOOK_EVENT,
                                                         ended: cost::KEY_LOOK + cost::KEY_LOOK_DUE,
                                                         released: cost::KEY_RELEASE + cost::KEY_RELEASE_VOICE, song: claim }]
    }
  end

  # Each weigh, look and claim of the voices' work, timed in bsnes by the program's phase marks
  # (SoundProgram::PHASES), comes within the terms of the looks' sum (EffectWakeCost, "What the
  # voices' work can cost") for what it did: an effect's voices weighed, its first step looked at as
  # it is asked, a later step or its end as it is due, the voices it holds let go of, and the song's
  # parts each claiming its voice, or passing over one an effect holds. Played on the program
  # whatever the bound says.
  def test_each_weigh_look_and_claim_of_the_voices_work_comes_within_its_terms
    look_shapes.each do |shape, (effects, most)|
      wakes = wake_phases(switching_songs(EVERY_VOICE, effects), frames: 130)
      switch = wakes.find { |wake| wake[:switching] && wake[:looking] }
      refute_nil switch, "#{shape}: a switch's wake looks at the effects"
      looks = spans(switch, :looking, %i[looked])
      assert_equal most.fetch(:looks).size, looks.size, "#{shape}: the switch's looks"
      looks.zip(most.fetch(:looks)).each { |took, terms| assert_operator took, :<=, terms, "#{shape}: a look at the switch, in cycles" }
      if most[:switch_song]
        spans(switch, :song_claiming, %i[song_claimed]).each { |took| assert_operator took, :<=, most[:switch_song], "#{shape}: the song's claims at the switch" }
      end
      all_spans = ->(from, to) { wakes.flat_map { |wake| spans(wake, from, to) } }
      { weighed: all_spans.call(:weighing, %i[looking weighed]), ended: all_spans.call(:looking, %i[releasing]),
        released: all_spans.call(:releasing, %i[released]), song: all_spans.call(:song_claiming, %i[song_claimed]) }.each do |kind, took|
        refute_empty took, "#{shape}: #{kind}"
        assert_operator took.max, :<=, most.fetch(kind), "#{shape}: #{kind}, in cycles"
      end
      next unless most[:stepped]

      stepped = wakes.reject { |wake| wake[:switching] }.flat_map { |wake| spans(wake, :looking, %i[looked]) }
      refute_empty stepped, "#{shape}: a later step looked at"
      assert_operator stepped.max, :<=, most[:stepped], "#{shape}: a later step looked at, in cycles"
    end
  end

  # An effect whose voices a higher one holds from an earlier wake is weighed and passed over, each
  # voice found held above it (EffectWakeCost::KEY_WEIGH_VOICE, the dearest way a voice is
  # weighed): a four-part effect asked every three passes under a four-part one sounding a long
  # note on every voice. Played on the program whatever the bound says.
  def test_an_effect_under_one_holding_its_voices_is_weighed_within_its_terms
    cost = SNES::EffectWakeCost
    held = wake_phases(held_voices_game, frames: 100).flat_map { |wake| spans(wake, :weighing, %i[weighed]) }

    refute_empty held, "an effect weighed and passed over"
    assert_operator held.max, :<=, cost::KEY_WEIGH + (4 * cost::KEY_WEIGH_VOICE), "a weigh with every voice held above, in cycles"
  end

  # An effect of a group cut off while it sounds but holds no voice, ranked above the voice's
  # holder, lets go of nothing, so the voices' work does not look at it: six of them cut off at one
  # mark (#cut_holding_nothing_game) look no longer than the key-on's sum allows its looks, and
  # every key-on of the game comes within the sum. Played on the program whatever the bound says.
  def test_effects_cut_off_holding_no_voice_are_not_looked_at
    game = cut_holding_nothing_game(6)
    cost = SNES::EffectWakeCost.from_program(game.program(console: :snes))
    cut = wake_phases(game, frames: 120).max_by { |wake| looks_column(wake) }

    assert_operator looks_column(cut), :<=, cost.key_on_parts[4], "the looks and the song's claims at the cut, in cycles"
    latest = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 120) }.map { |keyed| keyed.map(&:first).max }.max
    assert_operator latest, :<=, cost.key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f, "bsnes's latest key-on against the sum's"
  end

  # Each word of effects looked through one by one costs at most KEY_SCAN_WORD, beside its effects'
  # weighs and looks: one-note effects on the first square, the wave and the noise, eight words
  # apart in rank, asked at once against the first alone, under a song of one square. Played on the
  # program whatever the bound says.
  def test_a_word_looked_through_costs_at_most_its_term
    cost = SNES::EffectWakeCost
    plays = { 8 => :sine, 16 => :noise }
    effects = (0...17).to_h { |n| [:"e#{n}", Score.new(tempo: 150, parts: [Score::Part.new(plays: plays[n], notes: [Score::Note.new(at: 0, key: :C4)])])] }
    looks = [%i[e0], %i[e0 e8 e16]].map do |asked|
      asking(effects, asked, every: 6).then { |game| wake_phases(game, frames: 60) }.filter_map { |wake| looks_column(wake) if wake[:looking] }.max
    end
    word = cost::KEY_SCAN_WORD + cost::KEY_PASS + cost::KEY_WEIGH + cost::KEY_WEIGH_VOICE + cost::KEY_LOOK + cost::KEY_LOOK_EVENT
    assert_operator looks.last - looks.first, :<=, 2 * word, "two words more looked through, each its effect weighed and looked at, in cycles"
  end

  # What the looks' column spends beside its weighs, looks and the song's claims is at most
  # KEY_LOOKS, with one word looked through and one effect passed: a one-note effect asked as the
  # song of every voice switches. Played on the program whatever the bound says.
  def test_the_looks_begun_and_ended_cost_at_most_their_term
    cost = SNES::EffectWakeCost
    wake = wake_phases(switching_songs(EVERY_VOICE, staggered(1, [nil], again: false)), frames: 130).find { |each| each[:switching] && each[:looking] }
    timed = %i[weighing looking song_claiming].zip([%i[looking weighed], %i[looked releasing], %i[song_claimed]]).sum { |from, to| spans(wake, from, to).sum }

    assert_operator looks_column(wake) - timed, :<=, cost::KEY_LOOKS + cost::KEY_SCAN_WORD + cost::KEY_PASS, "the looks begun and ended, in cycles"
  end

  # Each effect of a word passed over costs at most KEY_PASS: eight one-note effects on one voice
  # asked as the song switches against four, the first of each keying the voice and the rest passed
  # over in the one word. Played on the program whatever the bound says.
  def test_an_effect_passed_over_costs_at_most_its_term
    looks = [4, 8].map do |count|
      wake = wake_phases(switching_songs(EVERY_VOICE, staggered(count, [nil], again: false)), frames: 130).find { |each| each[:switching] && each[:looking] }
      looks_column(wake)
    end
    assert_operator looks.last - looks.first, :<=, 4 * SNES::EffectWakeCost::KEY_PASS, "four effects more passed over, in cycles"
  end

  # The songs a switch is held to, each a list of its parts' kinds (nil for a square).
  SWITCHED_SONGS = { "one square" => [nil], "two squares" => [nil, nil], "two squares and the wave" => [nil, nil, :sine],
                     "every voice" => [nil, nil, :sine, :noise] }.freeze
  # The effects asked as a song switches, each its parts' kinds.
  SWITCH_EFFECTS = { "a one-note effect" => [nil], "a four-part effect" => [nil, nil, :sine, :noise] }.freeze
  MUSIC_VOLUME_SET = [false, true].freeze # Whether a game sets the music volume, each way
  WITHOUT_AND_WITH = [false, true].freeze # A setting left off, then given
  SEVERAL_PARTS = { "two squares" => [nil, nil], "every voice" => EVERY_VOICE }.freeze # The parts' kinds of effects of several voices

  # A wake that switches songs (play_song naming a new one, the game's first included) sets the new
  # song's parts up before the voices' work, and a game that sets the music volume writes each
  # voice at its level: the key-on's sum counts both, for songs of every size, with and without
  # the music volume, an effect of one note or of four parts asked on the switch's pass. Played on
  # the program whatever the bound says.
  def test_the_key_on_sum_is_never_sooner_than_bsnes_keys_the_note_at_a_song_switch
    SWITCHED_SONGS.each do |song, kinds|
      MUSIC_VOLUME_SET.each do |levels|
        SWITCH_EFFECTS.each do |asked, parts|
          game = switching_songs(kinds, staggered(1, parts, again: false), levels: levels)
          bound = SNES::EffectWakeCost.from_program(game.program(console: :snes)).key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
          latest = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 130) }.map { |keyed| keyed.map(&:first).max }.max

          assert_operator latest, :<=, bound, "#{song}#{' at a music volume' if levels}, #{asked} asked as it switches: bsnes's latest key-on against the sum's"
        end
      end
    end
  end

  # A switch stops every voice's wobble and shape (EffectWakeCost::KEY_SWITCH_STEPS): a song of
  # every voice whose notes wobble and step their shapes, with and without the music volume, an
  # effect of a note asked as it switches, keys no later than the key-on's sum. Played on the
  # program whatever the bound says.
  def test_the_key_on_sum_is_never_sooner_than_bsnes_for_a_song_whose_notes_step
    MUSIC_VOLUME_SET.each do |levels|
      game = switching_songs(SWITCHED_SONGS.fetch("every voice"), staggered(1, [nil], again: false), levels: levels, steps: true)
      bound = SNES::EffectWakeCost.from_program(game.program(console: :snes)).key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
      latest = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 130) }.map { |keyed| keyed.map(&:first).max }.max
      assert_operator latest, :<=, bound, "stepping notes#{' at a music volume' if levels}: bsnes's latest key-on against the sum's"
    end
  end

  # In a game at the music volume whose square notes change by themselves, each claim looks at the
  # note's envelope before it walks the notes held (SoundProgram#emit_claims), which
  # EffectWakeCost::CLAIM_ALONE counts. The instructions that adds to player_claim are found by
  # building it with and without the look, and their cycles counted from the SPC700's table
  # (fullsnes, "SPC700 Opcodes"): too few to time apart from the claim in bsnes.
  def test_a_claim_looking_at_a_note_changing_by_itself_costs_at_most_its_term
    plain = claim_bytes(alone: false)
    looking = claim_bytes(alone: true)
    from = plain.each_index.find { |at| plain[at] != looking[at] }
    added = looking[from, looking.size - plain.size]
    timed = []
    until added.empty?
      size, cycles = SPC700_TIMES.fetch(added.first) { flunk format("player_claim's look has an opcode the table here lacks: $%02X", added.first) }
      timed << cycles
      added = added.drop(size)
    end
    assert_equal 3, timed.size, "the look's instructions"
    assert_operator timed.sum, :<=, SNES::EffectWakeCost::CLAIM_ALONE, "the envelope looked at as a claim is made, in cycles"
  end

  # The SPC700 instructions player_claim's look is made of, by opcode: [its bytes, its cycles]
  # (fullsnes, "SPC700 Opcodes"): MOV A,dp+X; OR A,dp; MOV dp,A.
  SPC700_TIMES = { 0xF4 => [2, 4], 0x04 => [2, 3], 0xC4 => [2, 4] }.freeze

  # A square note that swells in writes its volume and gain apart from a plain note's, and every
  # square or wave note looks at its envelope as it is written (EffectWakeCost::KEY_WRITE_FADE,
  # KEY_WRITE_FADE_LOOKED); a square part's stream says each note's envelope, read ahead
  # (READ_AHEAD_FADE). A song of two notes a part, its square notes swelling and fading by turns,
  # against the same song held: what the voices written and the read-ahead take more, timed in bsnes
  # by the phase marks, is within those terms, and the key-on within the sum. Two squares, and
  # every voice.
  def test_a_note_fading_or_swelling_costs_at_most_its_terms
    cost = SNES::EffectWakeCost
    held_or_faded = [false, true]
    { [nil, nil] => [2 * cost::KEY_WRITE_FADE, 2 * cost::READ_AHEAD_FADE],
      EVERY_VOICE => [(2 * cost::KEY_WRITE_FADE) + cost::KEY_WRITE_FADE_LOOKED, 2 * cost::READ_AHEAD_FADE] }.each do |kinds, (written, read)|
      measured = held_or_faded.map do |fades|
        wakes = wake_phases(switching_songs(kinds, {}, fades: fades, notes: 2), frames: 130)
        [wakes.map { |wake| wake[:voices_written] - wake[:looks_done] }.max, wakes.map { |wake| wake[:wake_ended] - wake[:reading_ahead] }.max]
      end
      more = measured.transpose.map { |plain, faded| (faded - plain) * cost::CYCLES_A_SAMPLE }
      assert_operator more[0], :<=, written, "#{kinds.inspect}: the voices written, in cycles, against the fade's terms"
      assert_operator more[1], :<=, read, "#{kinds.inspect}: the read-ahead, in cycles, against the fade's term"
      game = switching_songs(kinds, {}, fades: true, notes: 2)
      bound = cost.from_program(game.program(console: :snes)).key_on / cost::CYCLES_A_SAMPLE.to_f
      assert_operator wake_key_ons(game, frames: 130).map { |keyed| keyed.map(&:first).max }.max, :<=, bound, "#{kinds.inspect}: bsnes's latest key-on against the sum's"
    end
  end

  # A note's slide is stepped at the end of every wake (EffectWakeCost::SLIDE_STEP): a lead of
  # notes that slide up, fast and then at a medium speed by turns, off the top of what the voice
  # plays, so a step writes the pitch and, where the slide leaves its wave length, the source.
  # The voices' steps, timed in bsnes by the phase marks, come within the term. A switch stops the
  # slide with every voice's wobble and shape (KEY_SWITCH_SLIDE): a song of every voice stepping,
  # its first square's notes sliding, against the same song with none, takes no more at the switch
  # than the term, and keys no later than the key-on's sum.
  def test_a_slide_costs_at_most_its_terms
    cost = SNES::EffectWakeCost
    climbing = VBlank.game("SLIDE STEP", consoles: %i[gba snes]) do
      song :tune do
        tempo 150
        voice(:lead) { 8.times { |i| note(:C6, :quarter, slide_up: i.even? ? :fast : :medium) } }
      end
      play_song :tune
      game_loop {}
    end
    stepped = wake_phases(climbing, frames: 130).map { |wake| wake[:reading_ahead] - wake[:walked] }.max - MARK_SAMPLES
    assert_operator stepped * cost::CYCLES_A_SAMPLE, :<=, cost::SLIDE_STEP, "the slide's step, in cycles, against its term"

    # A timer of 40 wakes a second has two frames due on some of its wakes, and the slide steps
    # once for each: the sum counts its term once a frame.
    slow = VBlank.game("SLOW SLIDE STEP", consoles: %i[gba snes]) do
      notes = Array.new(16) { |i| VBlank::Audio::Score::Note.new(at: i * 6, key: :C6, length: 6, slide_up: i.even? ? :fast : :medium) }
      sound_driver interrupts_per_second: 40
      songs(:music, [VBlank::Audio::Score.new(tempo: 60, ticks_per_beat: 24, parts: [VBlank::Audio::Score::Part.new(notes: notes)])]).play 0
      game_loop {}
    end
    two_frames = wake_phases(slow, frames: 130).map { |wake| wake[:reading_ahead] - wake[:walked] }.max - MARK_SAMPLES
    assert_operator two_frames * cost::CYCLES_A_SAMPLE, :>, cost::SLIDE_STEP, "a wake was found stepping the slide twice"
    assert_operator two_frames * cost::CYCLES_A_SAMPLE, :<=, 2 * cost::SLIDE_STEP, "two frames of the slide, in cycles, against their terms"

    switch = lambda do |slides|
      wakes = wake_phases(switching_songs(EVERY_VOICE, {}, steps: true, slides: slides, notes: 2), frames: 130)
      wakes.filter_map { |wake| wake[:switching] && (wake[:voices_planning] - wake[:switching]) }.max
    end
    assert_operator (switch.call(true) - switch.call(false)) * cost::CYCLES_A_SAMPLE, :<=, cost::KEY_SWITCH_SLIDE,
                    "the switch's stops looking for the slide's voice, in cycles, against its term"
    game = switching_songs(EVERY_VOICE, {}, steps: true, slides: true, notes: 2)
    bound = cost.from_program(game.program(console: :snes)).key_on / cost::CYCLES_A_SAMPLE.to_f
    assert_operator wake_key_ons(game, frames: 130).map { |keyed| keyed.map(&:first).max }.max, :<=, bound, "bsnes's latest key-on against the sum's"
  end

  # A song's note held swelling under the music volume is counted at the end of every wake
  # (EffectWakeCost::SWELL_STEP, SWELL_STEP_VOICE), taken up as it is heard (SWELL_START), let go at
  # a switch (KEY_SWITCH_SWELL, with KEY_SWITCH_STEPS where nothing else steps), and a drum hit that
  # swells writes its gain (KEY_WRITE_DRUM_SWELL). Long notes swelling on one square, two, and two
  # and the drum, under a music volume that drops and rises every pass, so every swell is struck at
  # every wake, against the same songs whose notes hold, timed in bsnes by the phase marks: each
  # span takes no more than its terms, and the key-on comes within the sum. A slide is taken up as
  # its note is heard (SLIDE_START): a lead whose last note slides, against one whose notes hold.
  # With no music volume, a swelling note's gain is fixed at its loudness as it is written and set
  # rising in the walk (KEY_WRITE_FADE, KEY_WRITE_DRUM_SWELL, SWELL_RISE): a square, then a drum.
  def test_a_swell_held_under_the_music_volume_costs_at_most_its_terms
    cost = SNES::EffectWakeCost
    { [1, false] => 1, [2, false] => 2, [2, true] => 3 }.each do |(squares, drum), swelling|
      plain, swells = WITHOUT_AND_WITH.map { |swell| swell_spans(swelling_game(squares, drum, swell)) }
      more = swells.zip(plain).to_h { |(name, took), (_, held)| [name, (took - held) * cost::CYCLES_A_SAMPLE] }
      shape = "#{squares} squares#{' and the drum' if drum}"
      assert_operator (swells[:stepped] - MARK_SAMPLES) * cost::CYCLES_A_SAMPLE, :<=, cost::SWELL_STEP + (swelling * cost::SWELL_STEP_VOICE),
                      "#{shape}: the swells counted, in cycles, against their terms"
      assert_operator more[:walk], :<=, (squares + (drum ? 1 : 0)) * (cost::SWELL_START + cost::SWELL_RISE),
                      "#{shape}: the walk, in cycles, against its terms"
      assert_operator more[:switch], :<=, cost::KEY_SWITCH_STEPS + cost::KEY_SWITCH_SWELL, "#{shape}: the switch, in cycles"
      assert_operator more[:written], :<=, (squares * cost::KEY_WRITE_FADE) + (drum ? cost::KEY_WRITE_DRUM_SWELL : 0),
                      "#{shape}: the voices written, in cycles, against their terms"
      game = swelling_game(squares, drum, true)
      bound = cost.from_program(game.program(console: :snes)).key_on / cost::CYCLES_A_SAMPLE.to_f
      assert_operator wake_key_ons(game, frames: 130).map { |keyed| keyed.map(&:first).max }.max, :<=, bound, "#{shape}: bsnes's latest key-on against the sum's"
    end
    wobbling = [false, true].map { |swell| swell_spans(swelling_game(1, false, swell, vibrato: true)) }
    assert_operator (wobbling[1][:switch] - wobbling[0][:switch]) * cost::CYCLES_A_SAMPLE, :<=, cost::KEY_SWITCH_SWELL,
                    "the switch's stops letting the swell go beside the wobble's, in cycles, against its term"
    drum_only = [false, true].map { |swell| swell_spans(swelling_game(1, true, swell, square_swells: false)) }
    assert_operator (drum_only[1][:written] - drum_only[0][:written]) * cost::CYCLES_A_SAMPLE, :<=, cost::KEY_WRITE_DRUM_SWELL,
                    "the drum hit swelling in, in cycles, against its term"
    { nil => cost::KEY_WRITE_FADE, noise: cost::KEY_WRITE_DRUM_SWELL }.each do |plays, written|
      plain, rising = WITHOUT_AND_WITH.map { |swells| swell_spans(rising_game(plays, swells)) }
      assert_operator (rising[:walk] - plain[:walk]) * cost::CYCLES_A_SAMPLE, :<=, cost::SWELL_RISE, "#{plays || :square}: the gain set rising, in cycles"
      assert_operator (rising[:written] - plain[:written]) * cost::CYCLES_A_SAMPLE, :<=, written, "#{plays || :square}: the note written swelling, in cycles"
    end
    sliding = [false, true].map { |slide| swell_spans(last_note_sliding(slide)) }
    assert_operator (sliding[1][:walk] - sliding[0][:walk]) * cost::CYCLES_A_SAMPLE, :<=, cost::SLIDE_START, "the slide taken up, in cycles, against its term"
  end

  # A game with no effects works out its voices first too (SoundProgram, "Voices first"), so the
  # same sum holds it: a song of two notes a part, which turns back to its start every other note,
  # switched every thirty passes, with and without the music volume, some or all of its parts'
  # notes wobbling and stepping their shapes. Each shape is admitted, and as built keys every note
  # within the budget and no later than the sum, and agrees with the interpreter.
  NO_EFFECT_SHAPES = {
    "every voice" => [SWITCHED_SONGS.fetch("every voice"), false],
    "every voice, one square stepping" => [SWITCHED_SONGS.fetch("every voice"), [0]],
    "every voice, a square and the wave stepping" => [SWITCHED_SONGS.fetch("every voice"), [0, 2]],
    "every voice, every part stepping" => [SWITCHED_SONGS.fetch("every voice"), true],
    "two squares and the wave, every part stepping" => [SWITCHED_SONGS.fetch("two squares and the wave"), true]
  }.freeze

  def test_a_game_with_no_effects_keys_within_the_bound
    NO_EFFECT_SHAPES.each do |shape, (kinds, steps)|
      MUSIC_VOLUME_SET.each do |levels|
        game = switching_songs(kinds, {}, levels: levels, notes: 2, steps: steps)
        program = game.program(console: :snes)
        cost = SNES::EffectWakeCost.from_program(program)
        named = "#{shape}#{' at a music volume' if levels}, no effects"
        assert_predicate cost, :fits?, named
        latest = wake_key_ons(game, frames: 130).map { |keyed| keyed.map(&:first).max }.max
        assert_operator latest, :<=, [KEY_ON_SAMPLES, cost.key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f].min, "#{named}: the latest key-on"
        SNES::CheckedRun.new.run(program, frames: 70)
      end
    end
  end

  # A song switched to is copied in as it stands at its start (SoundProgram, "A song switched to"),
  # and each part due is read at the end of the wake before, so a song of every voice at a music
  # volume, an effect of a note and one of four parts asked as it switches, keys every note within
  # the budget in bsnes. Played on the program whatever the bound says.
  def test_a_song_of_every_voice_at_a_music_volume_keys_within_the_budget_as_it_switches
    SWITCH_EFFECTS.each do |asked, parts|
      game = switching_songs(SWITCHED_SONGS.fetch("every voice"), staggered(1, parts, again: false), levels: true)
      latest = SNES::EffectWakeCost.passing_over { wake_key_ons(game, frames: 130) }.map { |keyed| keyed.map(&:first).max }.max

      assert_operator latest, :<=, KEY_ON_SAMPLES, "every voice at a music volume, #{asked} asked as it switches: the latest key-on"
    end
  end

  # A song of every voice, four effects of a note on the same voice and one of four parts, all asked
  # as the song switches, with and without the music volume: the bound admits the game, which as
  # built keys every note within the budget in bsnes and no sooner than the key-on's sum, and agrees
  # with the interpreter.
  def test_a_song_of_every_voice_and_five_effects_at_a_switch_keys_within_the_budget
    effects = staggered(4, [nil], again: false).merge(staggered(1, [nil, nil, :sine, :noise], again: false).transform_keys { |name| :"four_#{name}" })
    MUSIC_VOLUME_SET.each do |levels|
      game = switching_songs(SWITCHED_SONGS.fetch("every voice"), effects, levels: levels)
      program = game.program(console: :snes)
      cost = SNES::EffectWakeCost.from_program(program)
      named = "every voice#{' at a music volume' if levels}, five effects"
      assert_predicate cost, :fits?, named
      latest = wake_key_ons(game, frames: 130).map { |keyed| keyed.map(&:first).max }.max

      assert_operator latest, :<=, KEY_ON_SAMPLES, "#{named}: the latest key-on"
      assert_operator latest, :<=, cost.key_on / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f, "#{named}: bsnes's latest key-on against the sum's"
      SNES::CheckedRun.new.run(program, frames: 70)
    end
  end

  # A song of every voice and one effect of a note or of four parts, asked as the song switches,
  # with and without the music volume: the bound admits each game, and played as built it keys
  # every note within the budget and agrees with the interpreter.
  def test_a_song_of_every_voice_and_an_effect_fits_with_and_without_a_music_volume
    admitted = MUSIC_VOLUME_SET.product(SWITCH_EFFECTS.to_a).map { |levels, (asked, parts)| [asked, parts, levels] }
    admitted.each do |asked, parts, levels|
      every_voice = switching_songs(SWITCHED_SONGS.fetch("every voice"), staggered(1, parts, again: false), levels: levels)
      named = "every voice#{' at a music volume' if levels}, #{asked}"
      assert_predicate SNES::EffectWakeCost.from_program(every_voice.program(console: :snes)), :fits?, named
      latest = wake_key_ons(every_voice, frames: 130).map { |keyed| keyed.map(&:first).max }.max
      assert_operator latest, :<=, KEY_ON_SAMPLES, "#{named}, as built"
      SNES::CheckedRun.new.run(every_voice.program(console: :snes), frames: 70)
    end
  end

  # A game over the bound stays on the console's own player: forty-three one-note effects over a
  # song of a square. Their key-ons fit the budget, but all of them can start in one wake, which
  # takes the wake's sum past its frame.
  def test_a_game_over_the_effects_bound_stays_on_the_console_player
    program = game_over_two_squares(staggered(43, [nil], again: false), every: 80, second: false).program(console: :snes)
    cost = SNES::EffectWakeCost.from_program(program)

    assert_operator cost.key_on, :<=, SNES::EffectWakeCost::KEY_ON_CYCLES, "the key-ons fit"
    refute cost.fits?
    refute SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the console's player"
  end

  # Each piece of a song's recorded parts (SoundProgram, "Recorded parts"), timed in bsnes by the
  # program's phase marks, is what its terms of EffectWakeCost say ("Recorded parts"), on songs of one
  # lane and of four, each at its dearest: at a wake past its way back (#lanes_walking_game), every
  # place running out at once, and at a switch letting every place go (#lanes_switching_game). What
  # grows with the lanes is told from what does not by the two games.
  def test_each_piece_of_the_recorded_parts_comes_within_its_terms
    cost = SNES::EffectWakeCost
    one, four = [1, 4].map do |lanes|
      walking = lane_wakes(lanes_walking_game(lanes), frames: 680)
      switching = lane_wakes(lanes_switching_game(lanes), frames: 140)
      finished = dearest_span(walking, :lanes_keyed, :lanes_finished)
      { turn: lane_turns(walking).max, frame: lanes_frames(walking).max, finished: finished, rest: dearest_span(switching, :lanes_keyed, :lanes_finished) - finished,
        counted: dearest_span(walking, :lanes_counting, :lanes_preparing), ready: dearest_span(walking, :lanes_preparing, :wake_ended),
        kept: dearest_span(walking, :lanes_keeping, :lanes_counting), released: dearest_span(switching, :lanes_releasing, :lanes_released),
        opened: dearest_span(switching, :lanes_opening, :lanes_opened), logged: lane_log_entries(walking).max }
    end
    assert_term one[:turn], cost::LANE_NOTE + cost::LANE_PLACE, "a lane's note in the first place"
    assert_term four[:turn] - one[:turn], 3 * cost::LANE_PLACE, "three places more looked at"
    assert_term one[:frame] - one[:turn], cost::LANES_FRAME, "the lanes' frame itself"
    { finished: [cost::LANES_FINISH, cost::LANE_FINISH_NOTE], rest: [cost::OPEN_LANES_REST, cost::OPEN_LANE_REST], counted: [cost::LANES_COUNT, cost::LANE_COUNT],
      ready: [cost::PREPARE_LANES, cost::PREPARE_LANE], kept: [cost::KEEP_RECORDINGS, cost::KEEP_RECORDING], released: [cost::RELEASE_PLACES, cost::RELEASE_PLACE],
      opened: [cost::OPEN_LANES, cost::OPEN_LANE] }.each do |piece, (whole, each)|
      more = (four[piece] - one[piece]) / 3.0
      assert_term more, each, "#{piece}, each"
      assert_term one[piece] - more, whole, "#{piece}, begun and ended"
    end
    assert_operator four[:logged], :<=, cost::LANE_ENTRY, "a lane's entry in the walk"
  end

  # The game's own plays and stops (SoundProgram, "The game's own recordings"), timed in bsnes by
  # the program's phase marks: each turn of one, a play finding its place among eight and its voice
  # written, a stop looking at eight places and freeing them or none, and the places kept for a
  # reader.
  def test_plays_and_stops_of_recordings_come_within_their_terms
    cost = SNES::EffectWakeCost
    wakes = timer_wake_phases(plays_game, frames: 120)
    turns = wakes.flat_map { |wake| wake[:marks].select { |phase, _| phase == :recording_turn_begun }.each_cons(2).map { |(_, at), (_, later)| (later - at) * cost::CYCLES_A_SAMPLE } }
    assert_term turns.max - MARK_CYCLES, cost::KEY_RECORDING_TURN, "a turn of a play"

    # A stop of another recording, a stop of the one playing, then eight plays: each entry from its
    # mark to the next one's.
    entries = wakes.map { |wake| spans(wake, :recording_hearing, %i[recording_hearing]) }.select { |spent| spent.size == 9 }
    refute_empty entries
    assert_term entries.map(&:first).max, cost::KEY_RECORDING_STOP, "a stop that leaves eight places held"
    assert_term entries.map { |spent| spent[1] }.max, cost::KEY_RECORDING_STOP + (8 * cost::KEY_RECORDING_FREED), "a stop that frees eight places"
    assert_term entries.flat_map { |spent| spent.drop(2) }.max, cost::KEY_RECORDING_PLAY, "a play"
    kept = wakes.flat_map { |wake| spans(wake, :recordings_heard, %i[recordings_kept]) }.max - RET_CYCLES
    assert_term kept, cost::KEEP_RECORDINGS + (8 * cost::KEEP_RECORDING), "the places kept"

    sum = cost.from_program(plays_game.program(console: :snes))
    heard = cost::KEY_RECORDINGS_HEARD + (2 * cost::KEY_RECORDING_STOP) + (8 * (cost::KEY_RECORDING_FREED + cost::KEY_RECORDING_PLAY))
    spent = wakes.map { |wake| (wake[:recordings_heard] - wake[:recordings_hearing] - (marks_inside(wake, :recordings_hearing, :recordings_heard) * MARK_SAMPLES)) * cost::CYCLES_A_SAMPLE }
    assert_operator spent.max, :<=, heard, "a wake's plays and stops, together"
    ended = wakes.map { |wake| (wake[:wake_ended] - wake[:recordings_hearing]) * cost::CYCLES_A_SAMPLE }
    assert_operator ended.max, :<=, sum.wake, "the wake after them, against the sum"
    assert_operator wakes.flat_map { |wake| spans(wake, :blank_mixing, %i[blank_mixed]) }.max, :<=, sum.blank_work_cycles, "a blank's work on eight places"
  end

  # The wake's sum has a game's plays at the most one pass can send, a loop of plays as eight, times
  # the passes one wake can hear; a driver with too few cycles a tick for them is warned, naming the
  # recording.
  def test_the_sum_counts_the_most_plays_a_wake_can_hear
    counts = [Rational(8000, 133), 40].map do |rate|
      program = plays_game(rate: rate).program(console: :snes)
      SNES::Lowering::Sound.recording_calls_per_wake(program, SNES::Runtime::SoundProgram.timer_clock(program))
    end

    assert_equal [[8, 2], [16, 4]], counts.map { |count| [count.plays, count.stops] }
    refute SNES::EffectWakeCost.from_program(plays_game(rate: 100).program(console: :snes)).fits?
    errors = StringIO.new
    plays_game(rate: 100).build_rom(console: :snes, out: StringIO.new, err: errors, profile: false, from_cache: false)
    assert_includes errors.string, "the recording :long"
    assert_includes errors.string, "can fall behind"
  end

  # Each stop lets eight more plays be sent, so a loop that stops and plays is counted up to what
  # a pass can send, and one that can ask for more than that is warned, naming the recording.
  def test_a_loop_that_stops_and_plays_counts_what_a_pass_can_send
    assert_equal [16, 16, 32], per_wake(stopping_and_playing(times: 16))
    refute SNES::EffectWakeCost.from_program(stopping_and_playing(times: 16).program(console: :snes)).fits?
    refute_includes build_warnings(stopping_and_playing(times: 16)), "are lost"

    # A number of times the game does not write is counted as what a pass can send.
    assert_includes build_warnings(stopping_and_playing(times: :varies)), "the recording :long more than 32 times"
  end

  def test_a_short_loop_that_stops_and_plays_counts_its_own_number_of_times
    assert_equal [4, 4, 8], per_wake(stopping_and_playing(times: 4))
    assert_equal [8, 0, 8], per_wake(stopping_and_playing(times: 16, stopping: false))
    refute_includes build_warnings(stopping_and_playing(times: 4)), "are lost"
  end

  # A list the game adds to and clears holds no more than it was declared with, 16 for `[]`,
  # so its walk is counted that many times.
  def test_a_walk_of_a_list_that_changes_length_counts_no_more_than_the_list_holds
    game = stopping_and_playing_each_of_a_list

    assert_equal [16, 16, 32], per_wake(game)
    refute_includes build_warnings(game), "are lost"
  end

  private def stopping_and_playing_each_of_a_list
    tune = Score.new(tempo: 100, length: 16, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 8)])])
    VBlank.game("LIST LOOP", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: Rational(8000, 133)
      long = sample(:long, pcm: [60, -60] * 4000, rate: 8000, note: :C4)
      music = songs(:music, [tune])
      few = []
      pass = 0
      game_loop do
        pass += 1
        music.play 0
        few << pass if few.size < 4
        few.each do |number|
          if number > 2
            long.stop
            long.play
          end
        end
        few.clear if pass % 5 == 0
      end
    end
  end

  private def per_wake(game)
    program = game.program(console: :snes)
    SNES::Lowering::Sound.recording_calls_per_wake(program, SNES::Runtime::SoundProgram.timer_clock(program)).to_h.values
  end

  private def build_warnings(game)
    errors = StringIO.new
    game.build_rom(console: :snes, out: StringIO.new, err: errors, profile: false, from_cache: false)
    errors.string
  end

  # A game whose pass stops and plays a recording +times+ times round, a number it keeps for
  # :varies; with +stopping+ false it only plays.
  private def stopping_and_playing(times:, stopping: true)
    tune = Score.new(tempo: 100, length: 16, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 8)])])
    VBlank.game("LOOPS", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: Rational(8000, 133)
      long = sample(:long, pcm: [60, -60] * 4000, rate: 8000, note: :C4)
      music = songs(:music, [tune])
      kept = times == :varies ? 3 : times
      game_loop do
        music.play 0
        kept += 1 if times == :varies
        repeat(kept) do
          long.stop if stopping
          long.play
        end
      end
    end
  end

  # The key-on's sum and the wake's are never sooner than bsnes keys the latest note and ends the
  # wake, for songs of one to six recorded parts beside a square at their dearest, flat and shaped,
  # and the lanes' frame is never dearer than its part of the sum. The bound admits each, so each
  # keys every note within the budget.
  def test_the_sums_are_never_sooner_than_bsnes_for_recorded_parts
    [1, 2, 4, 6].each do |lanes|
      { "walking" => [lanes_walking_game(lanes), 680], "switching" => [lanes_switching_game(lanes), 140],
        "shaped, walking" => [lanes_walking_game(lanes, envelope: FALLING), 680], "shaped, switching" => [lanes_switching_game(lanes, envelope: FALLING), 140] }.each do |shape, (game, frames)|
        named = "#{shape}, #{lanes} lanes"
        assert_sums_hold(game, frames, named)
        assert_predicate SNES::EffectWakeCost.from_program(game.program(console: :snes)), :fits?, named
      end
    end
  end

  # What a lane that plays nothing costs a wake, timed in bsnes in a song of four lanes that play
  # once and then wait (lanes_walking_game): its wait counted off in the lanes' frame, its entry
  # passed over in the walk, and its look at the wake's end, each against its term and, in the last,
  # with one lane for the part that does not grow with the lanes.
  def test_a_lane_that_plays_nothing_comes_within_its_terms
    cost = SNES::EffectWakeCost
    four = lane_wakes(lanes_walking_game(4), frames: 400)
    waits = lane_spans(four, :lane_walking, :lane_walking).select { |spent| spent < cost::LANE_NOTE }.max # a lane that plays costs more
    assert_term waits, cost::LANE_WAIT, "a lane's wait counted off"
    entries = lane_log_entries(four).select { |spent| spent < 100 } # a lane that logs its note costs about twice that
    assert_term entries.max, cost::LANE_ENTRY_NONE, "an entry in the walk passed over"
    looked = [1, 4].map { |lanes| dearest_span(lane_wakes(lanes_walking_game(lanes), frames: 200), :lanes_preparing, :wake_ended) }
    assert_term (looked.last - looked.first) / 3.0, cost::PREPARE_IDLE, "a lane not due looked at"
  end

  # A song whose lanes play on frames of their own, a note and then one rest to the next lane's note
  # beside it: the sums are never below bsnes (the lanes' frame, the key-on and the wake's end), and
  # no wake the bound takes but the song's first (as it begins, and as it comes round) has all the
  # lanes playing, as none does.
  def test_lanes_playing_on_frames_of_their_own_are_summed_by_the_wake_and_never_below_bsnes
    cost = SNES::EffectWakeCost
    [3, 5].each do |lanes|
      together = lanes_walking_game(lanes)
      apart = staggered_lanes_game(lanes)
      assert_sums_hold(apart, 300, "#{lanes} lanes, one a frame")
      wakes = cost.from_program(apart.program(console: :snes)).lane_wake_sums.map(&:lane_wake)
      assert_operator wakes.count { |wake| wake.plays == lanes }, :<=, 2, "#{lanes} lanes, the wakes with every lane playing: the first, and the first again as the song comes round"
      assert_operator wakes.count { |wake| wake.plays == 2 }, :>=, 1, "#{lanes} lanes, a wake of two"
      assert_equal lanes, cost.from_program(together.program(console: :snes)).lane_wake_sums.map { |sums| sums.lane_wake.plays }.max, "#{lanes} lanes all on one frame"
    end
  end

  # A song of as many shaped recorded parts as a console's own song has, four to six, each a note every
  # other frame with every place holding one falling away, switched to and from another: the bound
  # admits it, and every note is keyed within the budget; seven with two squares are refused.
  def test_songs_of_four_to_six_shaped_recorded_parts_key_every_note_within_the_budget
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    [4, 5, 6].product([FALLING, FULL_AT_ONCE, chip]).each do |lanes, envelope|
      game = shaped_songs_game(lanes, envelope)
      named = "#{lanes} lanes of #{envelope}"
      assert_predicate SNES::EffectWakeCost.from_program(game.program(console: :snes)), :fits?, named
      assert_sums_hold(game, 150, named)
    end
    refute_predicate SNES::EffectWakeCost.from_program(shaped_songs_game(7, FALLING, squares: 2).program(console: :snes)), :fits?
  end

  # A recorded note is keyed on as its voice is written, whatever lanes follow: until then the voice's last
  # note, where it takes one over, is heard at the new one's pitch, which the interpreter never plays.
  def test_a_recorded_notes_voice_is_keyed_on_as_soon_as_it_is_written
    [nil, FALLING].each do |envelope|
      rom = shaped_songs_game(6, envelope).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
      VBlank::Playthroughs::Probe.open(rom) do |probe|
        probe.watch_sound
        writes = Array.new(100) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten.select { |write| write.chip == :dsp }
        pitched = {} # a voice -> when its pitch was written, not yet keyed on
        waits = writes.each_with_object([]) do |write, waited|
          pitched[write.address >> 4] ||= write.sample if write.address < 0x80 && write.address & 0xF == PITCH_LOW
          next unless write.address == KEY_ON

          waited.concat(pitched.select { |voice, _| write.value[voice] == 1 }.values.map { |at| write.sample - at })
          pitched.reject! { |voice, _| write.value[voice] == 1 }
        end
        assert_operator waits.size, :>, 100
        assert_operator waits.max, :<=, PITCHED_SAMPLES, "#{envelope ? 'shaped' : 'flat'}: samples from a voice's pitch to its key-on"
      end
    end
  end

  # What a shape adds to each piece: a note whose own place's note falls away, taking the quietest of
  # seven falling away and its own, each quieter than the place looked at before; and, where every other held
  # place was let go of at full in the same wake, taking the first of those, the last looked at. A note
  # more found no quieter at full only past as many lanes as half the places.
  def test_each_piece_of_recorded_notes_with_a_shape_comes_within_its_terms
    cost = SNES::EffectWakeCost
    lone = lane_wakes(lone_lane_game(FALLING), frames: 350)
    quietest = cost::LANE_NOTE + cost::LANE_SHAPED + (8 * (cost::LANE_PLACE + cost::LANE_PLACE_SHAPED))
    assert_term lane_turns(lone).max, quietest, "the quietest taken"
    assert_term lane_turns(lone).max - cost::LANE_NOTE - (8 * (cost::LANE_PLACE + cost::LANE_PLACE_SHAPED)), cost::LANE_SHAPED, "a shape in its turn"
    at_full = lane_turns(lane_wakes(shaped_lanes_game(8, FULL_AT_ONCE), frames: 150)).max
    assert_term at_full - lane_turns(lone).max, cost::LANE_FULL, "one at full taken"
    { 4 => 0, 5 => 2, 6 => 4, 8 => 8 }.each do |lanes, finding|
      assert_equal finding, cost.from_program(shaped_lanes_game(lanes, FALLING).program(console: :snes)).lanes_finding_full, "#{lanes} lanes"
    end

    flat, shaped = [nil, FALLING].map { |envelope| lane_wakes(lanes_walking_game(4, envelope: envelope), frames: 680) }
    added = ->(from, to) { (dearest_span(shaped, from, to) - dearest_span(flat, from, to)) / 4.0 }
    assert_term added.call(:lanes_keyed, :lanes_finished), cost::LANE_FINISH_ENVELOPE, "its envelope set"
    assert_term added.call(:lanes_preparing, :wake_ended), cost::PREPARE_SHAPED, "its first volume worked out"
    every_place = lane_wakes(lanes_walking_game(8, envelope: FALLING), frames: 680)
    counted = dearest_span(every_place, :lanes_counting, :lanes_preparing)
    assert_term counted - cost::LANES_COUNT - (8 * cost::LANE_COUNT), 8 * cost::LANE_COUNT_SHAPED, "every place counted off"
    assert_term dearest_span(every_place, :lanes_keeping, :lanes_counting), cost::KEEP_RECORDINGS + (8 * (cost::KEEP_RECORDING + cost::KEEP_LEVEL)), "the places kept"
    together = lane_wakes(holding_lanes_game(FALLING), frames: 120)
    assert_term dearest_span(together, :places_stepping, :lanes_keeping), cost::STEP_PLACES + (8 * cost::STEP_PLACE), "every place stepped, its note coming down to its sustain"

    released = dearest_span(lane_wakes(flat_lanes_switching_game, frames: 200), :lanes_releasing, :lanes_released)
    assert_term released - cost::RELEASE_PLACES - (8 * cost::RELEASE_PLACE), 8 * cost::RELEASE_PLACE_SHAPED, "every place let go of at a switch"
    opened = [nil, FALLING].map { |envelope| dearest_span(lane_wakes(lanes_switching_game(4, envelope: envelope), frames: 140), :lanes_opening, :lanes_opened) }
    assert_term opened.last - opened.first, 4 * cost::OPEN_LANE_SHAPED, "the lanes opened"
  end

  # What the sound chip's own envelopes add to each piece, in a game where a recorded note has one, over a
  # game whose second shape is worked out frame by frame; and a place no voice plays, over none.
  def test_the_chips_own_envelope_and_a_place_with_no_voice_come_within_their_terms
    cost = SNES::EffectWakeCost
    other, chip = [{ release: 0.2 }, CHIP].map { |envelope| lane_wakes(lone_lane_game(FALLING, chip: envelope), frames: 200) }
    assert_term lane_turns(chip).max - lane_turns(other).max, cost::LANE_CHIP, "its bytes written"
    assert_term dearest_span(chip, :lanes_preparing, :wake_ended) - dearest_span(other, :lanes_preparing, :wake_ended), cost::PREPARE_CHIP, "its bytes made ready"
    assert_term dearest_span(chip, :places_stepping, :lanes_keeping) - dearest_span(other, :places_stepping, :lanes_keeping), 8 * cost::STEP_PLACE_CHIP, "the chip's own looked for"
    opened = [FALLING, CHIP].map { |envelope| dearest_span(lane_wakes(lanes_switching_game(4, envelope: envelope), frames: 140), :lanes_opening, :lanes_opened) }
    assert_term opened.last - opened.first, 4 * cost::OPEN_LANE_CHIP, "the lanes opened"
    voiced, voiceless = [false, true].map { |beside| lane_turns(lane_wakes(lone_lane_game(FALLING, beside: beside), frames: 200)).max }
    assert_term voiceless - voiced, cost::LANE_VOICELESS, "a place with no voice"
  end

  # What gliding notes add to each piece, and what walking a recording played once to its end adds: in
  # four bytes, and in five where it is longer than two bytes count. A place's walk ends where its
  # samples left come to nothing exactly, its dearest frame (#walked_out_game).
  def test_each_piece_of_gliding_and_walked_recorded_notes_comes_within_its_terms
    cost = SNES::EffectWakeCost
    struck, gliding, walked, long = [{ glides: false, holds: true }, { glides: true, holds: true }, { glides: true, holds: false }, { glides: true, holds: false, samples: 66_000 }]
                                    .map { |settings| lane_wakes(gliding_lane_game(**settings), frames: 150) }
    finished = [struck, gliding, walked].map { |wakes| dearest_span(wakes, :lanes_keyed, :lanes_finished) }
    assert_term finished[1] - finished[0], cost::LANE_FINISH_GLIDES, "whether it glides"
    assert_term finished[2] - finished[1], 8 * cost::LANE_FINISH_WALKED, "what it walks, in eight bytes"
    # Past the song's start, whose lanes' rest is copied then.
    settled = lane_spans(long, :lanes_keyed, :lanes_finished).sort[-2]
    assert_term settled - finished[1], 9 * cost::LANE_FINISH_WALKED, "what it walks, in nine bytes"
    round = lane_wakes(gliding_lane_game(glides: true, holds: true, round: true), frames: 150)
    assert_term dearest_span(round, :lanes_preparing, :wake_ended) - dearest_span(struck, :lanes_preparing, :wake_ended), cost::PREPARE_GLIDES, "a glide read"
    short_count, long_count = [lane_wakes(walked_out_game(1330, rate: 8_000, held: 30), frames: 120), lane_wakes(walked_out_game(66_500, rate: 32_000, held: 140), frames: 300)]
                              .map { |wakes| dearest_span(wakes, :lanes_counting, :lanes_preparing) }
    assert_term short_count - cost::LANES_COUNT - cost::LANE_COUNT, cost::LANE_COUNT_WALKED, "a place walked out"
    assert_term long_count - short_count, cost::LANE_COUNT_WALKED_LONG, "a place walked out in five bytes"
    { struck: { glides: false, holds: true }, gliding: { glides: true, holds: true }, walked: { glides: true, holds: false } }.each do |named, settings|
      assert_sums_hold(gliding_lane_game(**settings), 150, named.to_s)
    end
  end

  # What a game whose recorded notes pan adds to each piece, over one whose notes sit in the middle: both
  # sides turned down, as the program works out the left and the right apart, the dearer held to the term.
  # And the sum counts each.
  def test_each_piece_of_panned_recorded_notes_comes_within_its_terms
    cost = SNES::EffectWakeCost
    pans = [nil, -0.5, 0.5]
    wakes_of = ->(frames, &game) { pans.map { |pan| lane_wakes(game.call(pan), frames: frames) } }
    added = ->(wakes, &timed) { wakes.map(&timed).then { |middle, *panned| panned.map { |spent| spent - middle } }.max }
    { 1 => nil, 4 => FALLING }.each do |lanes, envelope|
      walking = wakes_of.call(680) { |pan| lanes_walking_game(lanes, envelope: envelope, pan: pan) }
      assert_term added.call(walking) { |wakes| lane_turns(wakes).max }, cost::LANE_PAN, "#{lanes} lanes: its right side written"
      finished = added.call(walking) { |wakes| dearest_span(wakes, :lanes_keyed, :lanes_finished) }
      envelope ? assert_term(finished, lanes * cost::LANE_FINISH_PAN, "where it sits kept for its shape") : assert_equal(0, finished)
      assert_term added.call(walking) { |wakes| dearest_span(wakes, :lanes_preparing, :wake_ended) }, lanes * cost::PREPARE_PAN, "#{lanes} lanes: read and worked out"
    end
    switching = wakes_of.call(140) { |pan| lanes_switching_game(4, pan: pan) }
    assert_term added.call(switching) { |wakes| dearest_span(wakes, :lanes_opening, :lanes_opened) }, 4 * cost::OPEN_LANE_PAN, "the lanes opened"
    assert_term added.call(switching) { |wakes| dearest_span(wakes, :lanes_keyed, :lanes_finished) }, 4 * cost::OPEN_LANE_REST_PAN, "the rest of the lanes opened"
    holding = wakes_of.call(120) { |pan| holding_lanes_game(FALLING, pan: pan) }
    assert_term added.call(holding) { |wakes| dearest_span(wakes, :places_stepping, :lanes_keeping) }, 8 * cost::STEP_PLACE_PAN, "every place stepped"
    round = wakes_of.call(150) { |pan| gliding_lane_game(glides: true, holds: true, round: true, pan: pan) }
    ready = added.call(round) { |wakes| dearest_span(wakes, :lanes_preparing, :wake_ended) }
    assert_term ready - cost::PREPARE_PAN, cost::PREPARE_GLIDES_PAN, "a glide read"
    [nil, FALLING, CHIP].each do |shape|
      glides = lane_turns(lane_wakes(gliding_lane_game(glides: true, holds: true, round: true, pan: -0.5, shape: shape), frames: 150)).max
      note = cost::LANE_NOTE + cost::LANE_PLACE + cost::LANE_PAN + (shape ? cost::LANE_SHAPED : 0)
      assert_operator glides, :<=, note, "a glide to a side is no dearer than a note"
    end
    { "walking" => [lanes_walking_game(4, envelope: FALLING, pan: 0.5), 400], "switching" => [lanes_switching_game(4, pan: 0.5), 140],
      "gliding" => [gliding_lane_game(glides: true, holds: false, pan: 0.5), 150] }.each { |named, (game, frames)| assert_sums_hold(game, frames, "#{named}, panned") }
  end

  # ...to an effect's recorded event, with and without glides in the game.
  def test_an_effects_panned_recorded_note_comes_within_its_terms
    cost = SNES::EffectWakeCost
    pans = [nil, -0.5, 0.5]
    bend = [Score::Note.new(at: 0, key: :C4, length: 2), Score::Note.new(at: 2, key: :E4, length: 2, glides: true)]
    game = lambda do |glides, pan, plays|
      notes = glides ? bend : bend.first(1)
      effects = { m: organs(1, length: 3, pan: pan), b: Score.new(tempo: 150, parts: [Score::Part.new(plays: plays, pan: pan, notes: notes)]) }
      effect_lanes_game(effects, { m: [35, 60], b: [20, 60] }, envelope: plays == :organ ? FALLING : nil)
    end
    added = %i[organ flat].product([false, true]).to_h do |plays, glides|
      games = pans.map { |pan| game.call(glides, pan, plays) }
      middle, *panned = games.map { |one| effect_lane_turns(lane_wakes(one, frames: 130)).max }
      games.each { |one| assert_sums_hold(one, 130, "an effect's panned note") }
      [[plays, glides], panned.max - middle]
    end
    %i[organ flat].each do |plays|
      assert_term added[[plays, false]] - cost::LANE_PAN, cost::LANE_EVENT_PAN, "#{plays}: where it sits read and worked out"
      assert_operator added[[plays, true]], :<=, added[[plays, false]], "#{plays}: a glide looked for in the event's row, not its last byte"
    end
    [nil, FALLING, CHIP].product([-0.5, 0.5]) do |envelope, pan|
      game = gliding_effect_game(envelope, pan)
      note = cost::LANE_EFFECT + cost::LANE_EFFECT_STEP + cost.from_program(game.program(console: :snes)).lane_event_cycles
      assert_operator effect_lane_turns(lane_wakes(game, frames: 130)).max, :<=, note, "a glide that names a volume and a side is no dearer than a note"
      assert_sums_hold(game, 130, "an effect's glide")
    end
  end

  # An effect of one part of an organ shaped by +envelope+, a note panned to +pan+, one that glides to it at a
  # volume of its own, and one that glides naming neither.
  def gliding_effect_game(envelope, pan)
    notes = [Score::Note.new(at: 0, key: :C4, length: 5, pan: pan), Score::Note.new(at: 5, key: :E4, length: 4, glides: true, volume: 5, pan: pan),
             Score::Note.new(at: 9, key: :G4, length: 3, glides: true)]
    VBlank.game("GLIDING EFFECT", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, { m: Score.new(tempo: 150, parts: [Score::Part.new(plays: :organ, notes: notes)]) }
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 40
        sfx.play :m if n == 10
      end
    end
  end

  # What a game with a note at a volume of nought (CompactSongs::SILENT) adds to each piece, over one with
  # none: every lane's note told apart from one as its frame finishes, and every read past the rows told it
  # too, the dearest a note heard as a rest itself, read where a note at its own volume reads its volume. A note
  # heard as a rest plays and finishes as a rest does, cheaper than a note. And the sum counts each.
  def test_each_piece_of_notes_heard_as_rests_comes_within_its_terms
    cost = SNES::EffectWakeCost
    quiet_or_not = [false, true]
    volumes = [9, 0]
    { 1 => nil, 4 => FALLING }.each do |lanes, envelope|
      none, silent = quiet_or_not.map { |quiet| lane_wakes(lanes_walking_game(lanes, envelope: envelope, silent: quiet), frames: 680) }
      assert_equal lane_turns(none).max, lane_turns(silent).max, "#{lanes} lanes: a note keys as before"
      finished = [none, silent].map { |wakes| dearest_span(wakes, :lanes_keyed, :lanes_finished) }
      assert_term finished.last - finished.first, lanes * cost::LANE_FINISH_SILENT, "#{lanes} lanes: whether each is one told"
      ready = [none, silent].map { |wakes| dearest_span(wakes, :lanes_preparing, :wake_ended) }
      assert_operator ready.last - ready.first, :<=, lanes * cost::PREPARE_SILENT, "#{lanes} lanes: read past the rows"
    end
    [nil, FALLING].each do |envelope|
      struck, silent = volumes.map { |volume| lane_wakes(lone_lane_game(envelope, volume: volume), frames: 120) }
      ready = [struck, silent].map { |wakes| dearest_span(wakes, :lanes_preparing, :wake_ended) }
      assert_term ready.last - ready.first, cost::PREPARE_SILENT, "a note heard as a rest read, against one at its own volume"
      assert_operator lane_turns(silent).max, :<, lane_turns(struck).max, "played as a rest"
      assert_operator dearest_span(silent, :lanes_keyed, :lanes_finished), :<, dearest_span(struck, :lanes_keyed, :lanes_finished), "finished as a rest"
    end
    gliding = quiet_or_not.map { |quiet| gliding_lane_game(glides: true, holds: true, silent: quiet) }
    sums = gliding.map { |game| cost.from_program(game.program(console: :snes)) }
    timed = gliding.map { |game| lane_wakes(game, frames: 150) }
    finished = timed.map { |wakes| dearest_span(wakes, :lanes_keyed, :lanes_finished) }
    assert_term finished.last - finished.first, cost::LANE_FINISH_SILENT, "gliding: whether it is one told"
    assert_equal cost::LANE_FINISH_SILENT, sums.last.lanes_finish_cycles([]) - sums.first.lanes_finish_cycles([])
    ready = timed.map { |wakes| dearest_span(wakes, :lanes_preparing, :wake_ended) }
    assert_predicate ready.last - ready.first, :positive?, "gliding: read past the glides"
    assert_operator ready.last - ready.first, :<=, sums.last.places_ahead_cycles - sums.first.places_ahead_cycles, "gliding: within what the sum counts"
    [nil, FALLING, CHIP].each do |shape|
      glides = lane_turns(lane_wakes(gliding_lane_game(glides: true, holds: true, round: true, silent: true, shape: shape), frames: 150)).max
      assert_operator glides, :<=, cost::LANE_NOTE + cost::LANE_PLACE + (shape ? cost::LANE_SHAPED : 0), "a glide told from one is no dearer than a note"
    end
    assert_sums_hold(lanes_walking_game(4, envelope: FALLING, silent: true), 400, "walking, a note heard as a rest in the game")
  end

  # ...to an effect's recorded event: in a game with no glide, whether it is one, read from its last byte, or in one
  # whose notes pan, from the bits above its row, which the sum counts as the last byte; in one with glides,
  # nothing more. An effect's note heard as a rest is no dearer than its note.
  def test_an_effects_note_heard_as_a_rest_comes_within_its_terms
    cost = SNES::EffectWakeCost
    bend = [Score::Note.new(at: 0, key: :C4, length: 2), Score::Note.new(at: 2, key: :E4, length: 2, glides: true)]
    quiet = Score::Note.new(at: 5, key: :D4, length: 2, volume: 0) # after the effect's notes, on no more places
    turns = lambda do |glides, kind, pan = nil|
      heard_as_rest = Score.new(tempo: 150, parts: [Score::Part.new(plays: :flat, pan: pan, notes: [Score::Note.new(at: 0, key: :C4, length: 3, volume: 0)])])
      first = kind == :heard_as_rest ? heard_as_rest : organs(1, length: 3, plays: :flat, pan: pan)
      notes = (glides ? bend : bend.first(1)) + (kind == :none ? [] : [quiet])
      effects = { m: first, b: Score.new(tempo: 150, parts: [Score::Part.new(plays: :flat, pan: pan, notes: notes)]) }
      game = effect_lanes_game(effects, { m: [35, 60], b: [20, 60] })
      assert_sums_hold(game, 130, "an effect's note heard as a rest") unless kind == :none
      [effect_lane_turns(lane_wakes(game, frames: 130)).max, cost.from_program(game.program(console: :snes)).lane_event_cycles]
    end
    (none, _), (silent, _), (rested, _) = %i[none in_game heard_as_rest].map { |kind| turns.call(false, kind) }
    assert_term silent - none, cost::LANE_EVENT_SILENT, "whether it is one, read"
    assert_operator rested, :<=, silent, "heard as a rest, no dearer than a note"
    (panned_none, counted_none), (panned, counted) = %i[none in_game].map { |kind| turns.call(false, kind, 0.5) }
    assert_predicate panned - panned_none, :positive?, "panned: whether it is one, read above its row"
    assert_operator panned - panned_none, :<=, counted - counted_none, "panned: within what the sum counts"
    gliding = %i[none in_game].map { |kind| turns.call(true, kind).first }
    assert_equal gliding.first, gliding.last, "in a game whose notes glide, told from its glide"
  end

  # The sum counts what a note heard as a rest adds, each piece of it.
  def test_the_sums_count_what_notes_heard_as_rests_add
    cost = SNES::EffectWakeCost
    sums = ->(game) { cost.from_program(game.program(console: :snes)) }
    none, silent = [false, true].map { |quiet| sums.call(lanes_walking_game(4, envelope: FALLING, silent: quiet)) }
    assert_equal none.key_on, silent.key_on
    assert_equal 4 * cost::LANE_FINISH_SILENT, silent.lanes_finish_cycles([]) - none.lanes_finish_cycles([])
    assert_equal 4 * cost::PREPARE_SILENT, silent.places_ahead_cycles - none.places_ahead_cycles
    assert_equal cost::LANE_EVENT_SILENT, silent.lane_event_cycles - none.lane_event_cycles
    glides, glides_silent = [false, true].map { |quiet| sums.call(gliding_lane_game(glides: true, holds: true, silent: quiet)) }
    assert_equal glides.lane_event_cycles, glides_silent.lane_event_cycles
    assert_equal cost::PREPARE_SILENT, glides_silent.places_ahead_cycles - glides.places_ahead_cycles
  end

  # The sum counts what panned notes add, each piece of it, and a game whose notes sit in the middle, named or
  # not, costs what it did.
  def test_the_sums_count_what_panned_recorded_notes_add
    cost = SNES::EffectWakeCost
    sums = ->(game) { cost.from_program(game.program(console: :snes)) }
    none, middle, panned = [nil, :center, :left].map { |pan| sums.call(shaped_songs_game(4, FALLING, squares: 1, pan: pan)) }
    assert_equal [none.key_on, none.wake], [middle.key_on, middle.wake]
    assert_equal 4 * (cost::LANE_PAN + cost::OPEN_LANE_PAN), panned.key_on - none.key_on
    assert_equal 4 * cost::OPEN_LANE_PAN, panned.lane_switch_cycles - none.lane_switch_cycles
    assert_equal 4 * (cost::LANE_FINISH_PAN + cost::OPEN_LANE_REST_PAN), panned.lanes_finish_cycles([]) - none.lanes_finish_cycles([])
    assert_equal 4 * cost::PREPARE_PAN, panned.places_ahead_cycles - none.places_ahead_cycles
    assert_equal 8 * cost::STEP_PLACE_PAN, panned.wake_parts[3] - none.wake_parts[3]
    flat, flat_panned = [nil, :left].map { |pan| sums.call(shaped_songs_game(4, nil, pan: pan)) }
    assert_equal 4 * cost::OPEN_LANE_REST_PAN, flat_panned.lanes_finish_cycles([]) - flat.lanes_finish_cycles([])
    glides, glides_panned = [nil, :left].map { |pan| sums.call(gliding_lane_game(glides: true, holds: true, pan: pan)) }
    assert_equal cost::PREPARE_PAN + cost::PREPARE_GLIDES_PAN, glides_panned.places_ahead_cycles - glides.places_ahead_cycles
    assert_equal cost::LANE_PAN + cost::LANE_EVENT_PAN, glides_panned.lane_event_cycles - glides.lane_event_cycles
    assert_equal cost::LANE_PAN + cost::LANE_EVENT_PAN, flat_panned.lane_event_cycles - flat.lane_event_cycles
  end

  # Songs of six panned shaped parts alone and five beside two squares are admitted, as unpanned, and key every
  # note within the budget.
  def test_songs_of_panned_shaped_recorded_parts_key_every_note_within_the_budget
    { 6 => 0, 5 => 2 }.each do |lanes, squares|
      game = shaped_songs_game(lanes, SLOW, squares: squares, pan: 0.5)
      assert_predicate SNES::EffectWakeCost.from_program(game.program(console: :snes)), :fits?, "#{lanes} lanes"
      assert_sums_hold(game, 150, "#{lanes} panned lanes beside #{squares} squares")
    end
  end

  # Each piece of the effects' recorded parts (SoundProgram, "Recorded parts"), timed in bsnes by the
  # program's phase marks, is what its terms of EffectWakeCost say: an effect's turn in the lanes'
  # frame with nothing to do; a note of a later step, the first place free; the places given back at
  # its end, one of two, three of four and one of eight; and voice events passed over. And in the walk,
  # a step's events and an end's lanes logged.
  def test_each_piece_of_the_effects_recorded_parts_comes_within_its_terms
    cost = SNES::EffectWakeCost
    once = [35, 60]
    turns = ->(effects, asked) { effect_lane_turns(lane_wakes(effect_lanes_game(effects, asked), frames: 130)) }
    sounding = { m: organs(1, length: 3_000), n: organs(1, length: 3_000) }
    assert_term turns.call(sounding, { m: [35, 600], n: [35, 600] }).reject { |spent| spent > 200 }.max, cost::LANE_EFFECT, "a turn with nothing to do"
    later = Score.new(tempo: 150, parts: [Score::Part.new(plays: :organ, notes: [0, 7].map { |at| Score::Note.new(at: at, key: :C4, length: 3) })])
    note = cost::LANE_EFFECT + cost::LANE_EFFECT_STEP + cost::LANE_EVENT
    assert_term turns.call({ m: later }, { m: once }).max, note + (2 * cost::LANE_PLACE), "a later step's note"
    assert_operator turns.call({ m: organs(3, length: 3) }, { m: once }).max, :<=, note + (2 * cost::LANE_EVENT) + (9 * cost::LANE_PLACE), "three notes"
    one, passed = [[], [nil, :sine, :noise]].map { |beside| turns.call({ m: organs(1, length: 3, beside: beside) }, { m: once }).max }
    assert_term passed - one, 3 * cost::LANE_EVENT_PASSED, "three voice events passed over"
    release = ->(places, count) { cost::LANE_EFFECT + cost::LANE_EFFECT_RELEASE + (places * cost::LANE_EFFECT_PLACE) + (count * cost::LANE_EFFECT_GIVEN) }
    held = { held: [1, 1000] } # six organs held from the first pass
    { "an end of one place of two" => [{ m: organs(1, length: 3) }, { m: once }, 200..330, release.call(2, 1)],
      "an end of three places of four" => [{ m: organs(3, length: 3) }, { m: once }, 400..500, release.call(4, 3)],
      "an end of one place of eight" => [{ held: organs(6, length: 4_000, priority: 9), m: organs(1, length: 3) }, held.merge(m: once), 440..500, release.call(8, 1)] }
      .each { |piece, (effects, asked, range, term)| assert_term turns.call(effects, asked).select { |spent| range.cover?(spent) }.max, term, piece }

    walked = ->(count) { cost::WALK + cost::WALK_ASKS + cost::WALK_WORD + cost::START_FREE + cost::LANE_STEP_WALKED + (count * cost::LANE_EVENT_WALKED) }
    ended = ->(count) { cost::WALK + cost::ENDED + cost::LANE_FINISH + (count * cost::LANE_RELEASED) }
    [1, 3].each do |count|
      wakes = lane_wakes(effect_lanes_game({ m: organs(count, length: 3) }, { m: once }), frames: 130)
      spans = wakes.flat_map { |wake| wake[:marks].each_cons(2).filter_map { |(phase, from), (_, to)| (to - from - MARK_CYCLES).round if phase == :effect_walking } }.uniq.sort
      assert_operator spans[-1], :<=, walked.call(count), "#{count} recorded events walked, against their terms"
      assert_operator spans.reverse.find { |spent| spent < spans[-1] - 100 }, :<=, ended.call(count), "an end of #{count} lanes walked, against its terms"
    end

    # The song's lanes take their turn inside the effects' where the song outranks one, which is dearer
    # than after them all: the lane's note in the first place and then the effect's in the second.
    [[1, 10], [10, 1]].map { |song, effect| tune_beside_an_effect_game(song, effect) }.each_with_index do |game, under|
      frame = lanes_frames(lane_wakes(game, frames: 120)).max
      played = cost::LANES_FRAME + cost::LANE_NOTE + note + (3 * cost::LANE_PLACE)
      under.zero? ? assert_operator(frame - played, :<=, cost::LANES_SHARED) : assert_term(frame - played, cost::LANES_SHARED, "the effects' turns begun and ended, the song's among them")
      assert_sums_hold(game, 120, "a lane beside an effect")
    end
  end

  # A recorded note of an effect, where the lanes are more than the places and every place is held by one
  # of lower rank: it takes the lowest, each looked at as low as the one before, over one that found
  # a place free in such a game; and what keeping its rank adds to a song's lane.
  def test_a_recorded_note_taking_a_lower_ranked_place_comes_within_its_terms
    cost = SNES::EffectWakeCost
    effects = { h: organs(8, length: 4_000), m: organs(1, length: 9, priority: 9) }
    free, full = [{ m: [35, 40] }, { h: [1, 40], m: [35, 40] }].map do |asked|
      effect_lane_turns(lane_wakes(effect_lanes_game(effects, asked), frames: 130)).select { |spent| spent < 1_000 }.max
    end
    taken = free - cost::LANE_EVENT - cost::LANE_CONTENDED - (2 * cost::LANE_PLACE) # in the second place, the tune's lane in the first
    assert_term full - taken - cost::LANE_EVENT - cost::LANE_CONTENDED - (8 * cost::LANE_PLACE), (8 * cost::LANE_PLACE_BELOW) + cost::LANE_BELOW_TAKEN, "the lowest taken"
    eight, nine = [{}, { m: organs(1, length: 3) }].map { |others| lane_turns(lane_wakes(eight_lanes_switching_game(others), frames: 200), ended: LANE_TURNS_END + (others.empty? ? 0 : EFFECT_TURNS_END)).max }
    assert_term nine - eight, cost::LANE_CONTENDED, "its rank kept"
    assert_sums_hold(effect_lanes_game(effects, { h: [1, 40], m: [35, 40] }), 130, "past the places")
  end

  # What effects with recorded parts add to a song's lanes after their key-ons, and what one whose parts
  # cut their own notes adds to a shaped note of the song's and to one of its own.
  def test_a_songs_lane_beside_effects_with_recorded_parts_comes_within_its_terms
    cost = SNES::EffectWakeCost
    alone, beside, cuts = [{}, { m: organs(1, length: 3) }, { m: organs(1, length: 3, cuts_own_notes: true) }]
                          .map { |effects| lane_wakes(lone_lane_game(FALLING, effects: effects), frames: 200) }
    finished = [alone, beside].map { |wakes| dearest_span(wakes, :lanes_keyed, :lanes_finished) }
    assert_term finished.last - finished.first, cost::LANE_FINISH_SHARED, "a lane's log entry kept"
    assert_term lane_turns(cuts).max - lane_turns(beside).max, cost::LANE_CUTS, "whose it is looked at"
    both = [false, true]
    [1, 3].each do |count|
      games = both.map { |cut| full_places_game(count, SLOW, cuts: cut) }
      turns = games.map { |game| effect_lane_turns(lane_wakes(game, frames: 130)).max }
      assert_term turns.last - turns.first, count * (cost::LANE_EVENT_OWNED + (8 * cost::LANE_PLACE_OWNED)), "#{count} notes: one of its part's looked for"
      games.zip(turns).each do |game, turn|
        sums = cost.from_program(game.program(console: :snes))
        assert_operator turn, :<=, cost::LANE_EFFECT + cost::LANE_EFFECT_STEP + (count * (sums.lane_event_cycles + cost::LANE_FULL)), "#{count} notes, each against its sum"
      end
    end
    bend = ->(glides) { Score.new(tempo: 150, parts: [Score::Part.new(plays: :organ, notes: [Score::Note.new(at: 0, key: :C4, length: 2), Score::Note.new(at: 2, key: :E4, length: 2, **(glides ? { glides: true } : {}))])]) }
    plain, glides = [false, true].map { |glide| effect_lane_turns(lane_wakes(effect_lanes_game({ m: organs(1, length: 3), b: bend.call(glide) }, { m: [35, 60] }), frames: 130)).max }
    assert_term glides - plain, cost::LANE_EVENT_GLIDES, "whether an effect's note glides"
  end

  # An effect's end giving back notes with and without a shape, in a game with shapes; past its own notes
  # falling away already; and each effect's turn with its first volume worked out.
  def test_an_effects_end_past_shaped_notes_comes_within_its_terms
    cost = SNES::EffectWakeCost
    held = { held: organs(4, length: 4_000, priority: 9) }
    # The turn that gives the notes back is below the turn that starts them. One organ's start
    # is under 660 now that a note is made ready in less, so its bound is below its start.
    given = [[1, 600], [3, 660]].map do |count, start_of_next|
      wakes = lane_wakes(effect_lanes_game({ **held, m: organs(count, length: 3, plays: :flat) }, { held: [1, 1000], m: [35, 60] }, envelope: FALLING), frames: 130)
      effect_lane_turns(wakes).select { |spent| spent > cost::LANE_EFFECT && spent < start_of_next }.max
    end
    assert_term given.last - given.first, 2 * (cost::LANE_EFFECT_GIVEN + cost::LANE_EFFECT_SHAPED), "two more given back"
    ends = [3, 7].map do |count|
      notes = Array.new(count) { |at| Score::Note.new(at: at, key: :C4, length: 1) }
      effect = Score.new(tempo: 150, parts: [Score::Part.new(plays: :organ, notes: notes)])
      wakes = lane_wakes(effect_lanes_game({ m: effect }, { m: [35, 60] }, envelope: { release: 0.9 }), frames: 130)
      effect_lane_turns(wakes).select { |spent| spent > cost::LANE_EFFECT && spent < 600 }.max
    end
    assert_term ends.last - ends.first, 4 * cost::LANE_EFFECT_PLACE_SHAPED, "four more falling away"

    release = cost::LANE_EFFECT_RELEASE + (8 * (cost::LANE_EFFECT_PLACE + cost::LANE_EFFECT_PLACE_SHAPED)) + cost::LANE_EFFECT_GIVEN + cost::LANE_EFFECT_SHAPED
    { nil => 0, :g => release }.each do |group, released|
      game = effect_lanes_game({ m: organs(1, length: 9, **(group ? { group: group } : {})) }, { m: [0, 3] }, envelope: FALLING)
      sums = cost.from_program(game.program(console: :snes))
      turn = effect_lane_turns(lane_wakes(game, frames: 130)).max
      assert_operator turn, :<=, cost::LANE_EFFECT + cost::LANE_EFFECT_STEP + released + sums.lane_event_cycles, "asked again, group #{group.inspect}"
    end
  end

  # What sound effects with recorded parts add to a switch letting the song's places go: whose each place
  # is looked at. Eight lanes hold the eight places, beside an effect that plays a recording and beside
  # none, and the sum counts the look at each.
  def test_the_places_let_go_of_beside_effects_come_within_their_terms
    cost = SNES::EffectWakeCost
    released, switches = [{}, { m: organs(1, length: 3) }].map do |effects|
      game = eight_lanes_switching_game(effects)
      [dearest_span(lane_wakes(game, frames: 200), :lanes_releasing, :lanes_released), cost.from_program(game.program(console: :snes)).lane_switch_cycles]
    end.transpose
    assert_term released.last - released.first, 8 * cost::RELEASE_PLACE_SHARED, "whose each place is"
    assert_equal 8 * cost::RELEASE_PLACE_SHARED, switches.last - switches.first, "the sum's look at each place"
  end

  # The key-on's sum and the wake's are never sooner than bsnes for recorded notes with shapes, in a
  # song and in an effect cut off and asked again; and a game the bound admits keys every note within
  # the budget.
  def test_the_sums_are_never_sooner_than_bsnes_for_recorded_notes_with_shapes
    sample = SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
    falling = { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.3 }
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    { "one lane" => shaped_lanes_game(1, falling), "three lanes" => shaped_lanes_game(3, falling), "the chip's own" => shaped_lanes_game(2, chip),
      "an effect" => effect_lanes_game({ m: organs(1, length: 9, group: :g) }, { m: [0, 1] }, envelope: falling) }.each do |named, game|
      cost = SNES::EffectWakeCost.from_program(game.program(console: :snes))
      wakes = lane_wakes(game, frames: 150)
      latest = wakes.filter_map { |wake| wake[:keys].max }.max
      ended = wakes.filter_map { |wake| wake[:marks].find { |phase, _| phase == :wake_ended }&.last }.max / sample

      assert_operator latest, :<=, cost.key_on / sample, "#{named}: the latest key-on, in samples"
      assert_operator ended, :<=, cost.wake / sample, "#{named}: the wake's end, in samples"
      assert_operator latest, :<=, KEY_ON_SAMPLES, "#{named}: admitted, so within the budget" if cost.fits?
    end
  end

  # What sound effects with recorded parts add to an effect's end in the walk, over the end of one in a
  # game with none, which holds no voice then (an effect ranked over it has taken it): its lanes
  # looked through and each whose place was given back logged; and to the end of an effect with no
  # recorded part beside them, which the sum counts too.
  def test_an_effects_end_looking_for_its_lanes_comes_within_its_terms
    cost = SNES::EffectWakeCost
    note = ->(length) { [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: length)])] }
    over = { over: Score.new(tempo: 150, priority: 9, parts: note.call(90)) }
    plain = { m: Score.new(tempo: 150, priority: 5, parts: note.call(3)) }
    lanes = { lane: organs(1, length: 3) }
    asked = { over: [34, 60], m: [35, 60] }
    games = [{ lane: Score.new(tempo: 150, parts: note.call(3)) }, lanes].map { |last| effect_lanes_game({ **over, **plain, **last }, asked) }
    plain_end, plain_end_beside = games.map { |game| end_walk(game, effect: 1, lasting: 3) }
    starts = games.map { |game| effect_walks(game, 0).max } # a step's one event, the voices' work having looked at it
    assert_term starts.last - starts.first, cost::EVENT_SHARED, "an event looked at for a recorded part's"
    lane_end = end_walk(effect_lanes_game({ m: organs(1, length: 3) }, { m: [35, 60] }), effect: 0, lasting: 3)
    looked = plain_end_beside - plain_end
    assert_operator looked, :>, 0, "an end with no recorded part beside one that has some"
    assert_operator looked, :<=, cost::LANE_FINISH, "an end with no recorded part, against its term"
    assert_term lane_end - plain_end - cost::LANE_RELEASED, cost::LANE_FINISH, "an end of one lane past the lane logged"

    wake = ->(effects) { cost.from_program(effect_lanes_game(effects, {}).program(console: :snes)).wake }
    more = { n: Score.new(tempo: 150, priority: 4, parts: note.call(3)) }
    added = [{ lane: Score.new(tempo: 150, parts: note.call(3)) }, lanes].map do |last|
      wake.call({ **over, **plain, **more, **last }) - wake.call({ **over, **plain, **last })
    end
    # An effect is in one state in a wake, so its end's look is counted as far as the end is dearer than its start.
    assert_equal cost::ENDED + cost::LANE_FINISH - cost::START_FREE, added.last - added.first, "the sum counts the look at a plain effect's end"
  end

  # The key-on's sum and the wake's are never sooner than bsnes for effects that play recordings, each
  # asked as the last one's notes are still held and cut off and asked again, beside a song with lanes
  # and beside voice parts, and where more are held than there are places; and a game the bound
  # admits keys every note within the budget.
  def test_the_sums_are_never_sooner_than_bsnes_for_effects_with_recorded_parts
    sample = SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
    { "one note" => [{ m: organs(1, length: 9, group: :g) }, { m: [0, 1] }],
      "three notes over voice parts" => [{ m: organs(3, length: 9, group: :g, beside: [nil, :noise], priority: 5) }, { m: [0, 1] }],
      "two effects" => [{ m: organs(1, length: 2, priority: 4), n: organs(2, length: 3) }, { m: [0, 2], n: [0, 1] }],
      "past the places" => [(0...8).to_h { |number| [:"h#{number}", organs(1, length: 30)] }.merge(m: organs(3, length: 9, priority: 9)),
                            (0...8).to_h { |number| [:"h#{number}", [1, 40]] }.merge(m: [35, 40])] }.each do |named, (effects, asked)|
      game = effect_lanes_game(effects, asked)
      cost = SNES::EffectWakeCost.from_program(game.program(console: :snes))
      wakes = lane_wakes(game, frames: 130)
      latest = wakes.filter_map { |wake| wake[:keys].max }.max
      ended = wakes.filter_map { |wake| wake[:marks].find { |phase, _| phase == :wake_ended }&.last }.max / sample

      assert_operator latest, :<=, cost.key_on / sample, "#{named}: the latest key-on, in samples"
      assert_operator ended, :<=, cost.wake / sample, "#{named}: the wake's end, in samples"
      assert_operator latest, :<=, KEY_ON_SAMPLES, "#{named}: admitted, so within the budget" if cost.fits?
    end
  end

  # Every voice part of a song at its dearest, each note at its way back read after its volume, on a
  # row past CompactSongs::ROW_LIMIT, with a long wait after it (#four_voices_walking_game): the
  # song's frame in the walk of a game with no recorded part comes within its parts at SONG_PART, and
  # in one with a lane after them, every voice part's entries in the walk order within as many at
  # LANE_VOICE_PART. A part's cost grows with its place, so each is held to the parts together.
  def test_each_part_of_a_song_comes_within_its_terms
    cost = SNES::EffectWakeCost
    plain = lane_wakes(four_voices_walking_game(lane: false), frames: 700).filter_map do |wake|
      marks = wake[:marks]
      from = marks.index { |phase, _| phase == :voices_written } or next
      to = marks.index { |phase, _| phase == :walked } or next
      (marks[to].last - marks[from].last - (MARK_CYCLES * (to - from))).round
    end
    refute_empty plain, "the walk timed"
    assert_operator plain.max, :<=, cost::SONG + (4 * cost::SONG_PART), "the song's frame of four parts, in cycles, against its terms"

    entries = lane_wakes(four_voices_walking_game(lane: true), frames: 700).filter_map do |wake|
      marks = wake[:marks]
      voices = marks.each_index.select { |at| marks[at].first == :walk_entry && marks[at + 1]&.first == :walk_entry }.first(4)
      voices.sum { |at| (marks[at + 1].last - marks[at].last - MARK_CYCLES).round } if voices.size == 4
    end
    refute_empty entries, "the voice parts' entries timed"
    assert_operator entries.max, :<=, 4 * cost::LANE_VOICE_PART, "four voice parts' entries in the walk order, in cycles, against their terms"
  end

  # The same for parts among the last voices first taken: the song before them takes other voices
  # first (#late_voices_walking_game), so each part's note looks past those for its own
  # (SoundProgram's player_claim): two squares after the noise and the wave, and the wave and the
  # noise each after the three others. The parts come within their terms, and nine tenths of them
  # would be too little.
  def test_each_part_of_a_song_claiming_a_late_voice_comes_within_its_terms
    cost = SNES::EffectWakeCost
    { [:noise, :sine, nil, nil] => [nil, nil], [nil, nil, :noise, :sine] => [:sine], [nil, nil, :sine, :noise] => [:noise] }.each do |first, kinds|
      parts = kinds.size
      named = "#{kinds.inspect} after #{first.inspect}"
      plain = lane_wakes(late_voices_walking_game(first, kinds, lane: false), frames: 1300).filter_map { |wake| walk_frame(wake, :voices_written) }
      plain = plain.drop(SETTLED_FRAMES) # past the song before
      refute_empty plain, "the walk timed"
      assert_operator plain.max, :<=, cost::SONG + (parts * cost::SONG_PART), "#{named}: the song's frame, in cycles, against its terms"
      assert_operator plain.max, :>, cost::SONG + (parts * cost::SONG_PART * 9 / 10), "#{named}: the shape is the dearest"

      laned = lane_wakes(late_voices_walking_game(first, kinds, lane: true), frames: 1300)
      frames = laned.filter_map { |wake| walk_frame(wake, :lanes_finished) }
      frames = frames.drop(SETTLED_FRAMES)
      terms = cost::SONG + (parts * cost::LANE_VOICE_PART) + cost::LANE_ENTRY
      assert_operator frames.max, :<=, terms, "#{named}: with a lane, the song's frame against its terms"
      assert_operator frames.max, :>, terms - (parts * cost::LANE_VOICE_PART / 10), "#{named}: the shape is the dearest"
    end
  end

  # The key-on's sum and the wake's are never sooner than bsnes for a song of every voice at its
  # dearest ahead of a lane (#four_voices_walking_game).
  def test_the_sums_are_never_sooner_than_bsnes_for_voice_parts_ahead_of_a_lane
    sample = SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
    game = four_voices_walking_game(lane: true)
    cost = SNES::EffectWakeCost.from_program(game.program(console: :snes))
    wakes = lane_wakes(game, frames: 700)
    latest = wakes.filter_map { |wake| wake[:keys].max }.max
    ended = wakes.filter_map { |wake| wake[:marks].find { |phase, _| phase == :wake_ended }&.last }.max / sample

    assert_operator latest, :<=, cost.key_on / sample, "the latest key-on, in samples"
    assert_operator ended, :<=, cost.wake / sample, "the wake's end, in samples"
  end

  # The key-on's sum and the wake's are never sooner than bsnes for songs of one and two recorded
  # parts at their dearest (#lanes_walking_game) beside sound effects asked on every pass, so each is
  # cut off and started again at every wake: one of four parts ranked over the tune, walked before
  # its frame, and one of a note at the tune's rank, walked after it; and a game the bound admits
  # keys every note within the budget.
  def test_the_sums_are_never_sooner_than_bsnes_for_recorded_parts_beside_effects
    sample = SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
    over = Score.new(tempo: 150, priority: 10, parts: EVERY_VOICE.map { |plays| Score::Part.new(plays: plays, notes: [Score::Note.new(at: 0, key: :E5)]) })
    under = one(:G5)
    [1, 2].each do |places|
      game = lanes_walking_game(places, effects: { over: over, under: under })
      cost = SNES::EffectWakeCost.from_program(game.program(console: :snes))
      wakes = lane_wakes(game, frames: 680)
      latest = wakes.filter_map { |wake| wake[:keys].max }.max
      ended = wakes.filter_map { |wake| wake[:marks].find { |phase, _| phase == :wake_ended }&.last }.max / sample

      assert_operator latest, :<=, cost.key_on / sample, "#{places} lanes: the latest key-on, in samples"
      assert_operator ended, :<=, cost.wake / sample, "#{places} lanes: the wake's end, in samples"
      assert_operator latest, :<=, KEY_ON_SAMPLES, "#{places} lanes: admitted, so within the budget" if cost.fits?
    end
  end

  # What a song that plays once adds (SoundProgram, "A song that plays once"), timed in bsnes against the
  # same game whose songs come round: a switch looking at the end and reading the song's frames, at its
  # dearest where the game stops the song and names it again as it ends (KEY_SWITCH_ENDS), and the song's frame counted
  # off, at its dearest its end reached or its count's low byte run out (SONG_ENDS). Every other switch, a
  # switch to no song at an end and a wake finding the ended song still named, comes within the switch's
  # part of the sum.
  def test_a_song_that_plays_once_comes_within_its_terms
    cost = SNES::EffectWakeCost
    round_and_once = [false, true]
    [[nil], EVERY_VOICE].each do |kinds|
      restarted = round_and_once.map { |plays_once| lane_wakes(once_or_round_game(plays_once, length: 40, kinds: kinds, restart: true), frames: 190) }
      restarts = restarted.map { |wakes| lane_spans(wakes, :switching, :voices_planning) }
      assert_term restarts.last.max - restarts.first.max, cost::KEY_SWITCH_ENDS, "#{kinds.size} parts: a song stopped and named again as it ends"
      ending = round_and_once.map { |plays_once| lane_wakes(once_or_round_game(plays_once, length: 40, kinds: kinds), frames: 190) }
      switches = ending.map { |wakes| lane_spans(wakes, :switching, :voices_planning) }
      assert_operator switches.last.max - switches.first.max, :<=, cost::KEY_SWITCH_ENDS, "#{kinds.size} parts: a song asked as another ends"
      parts = cost.from_program(once_or_round_game(true, length: 40, kinds: kinds).program(console: :snes)).key_on_parts
      assert_operator switches.last.max, :<=, parts[2], "#{kinds.size} parts: every switch against its part of the sum"
      long = round_and_once.map { |plays_once| lane_wakes(once_or_round_game(plays_once, length: 300, kinds: kinds), frames: 330) }
      ordinary = long.map { |wakes| lane_spans(wakes, :switching, :voices_planning).max }
      assert_operator ordinary.last - ordinary.first, :<=, cost::KEY_SWITCH_ENDS, "#{kinds.size} parts: a switch from a song playing"
      walks = long.map { |wakes| song_walks_from_first_switch(wakes) }
      counted = walks.first.zip(walks.last).filter_map { |round, once| once - round if round && once }
      assert_term counted.max, cost::SONG_ENDS, "#{kinds.size} parts: the song's frame counted off, past 256 frames"
    end
  end

  # The sums count what a song that plays once adds, and hold a game of them.
  def test_the_sums_count_what_a_song_that_plays_once_adds
    cost = SNES::EffectWakeCost
    round, once = [false, true].map { |plays_once| cost.from_program(once_or_round_game(plays_once, length: 40, kinds: EVERY_VOICE).program(console: :snes)) }
    assert_equal cost::KEY_SWITCH_ENDS, once.key_on - round.key_on
    assert_equal cost::KEY_SWITCH_ENDS + cost::SONG_ENDS, once.wake - round.wake
    wakes = lane_wakes(once_or_round_game(true, length: 40, kinds: EVERY_VOICE), frames: 190)
    assert_operator wakes.filter_map { |wake| wake[:keys].max }.max * cost::CYCLES_A_SAMPLE, :<=, once.key_on, "every voice: the latest key-on"
    assert_operator wakes.filter_map { |wake| wake[:marks].find { |phase, _| phase == :wake_ended }&.last }.max, :<=, once.wake, "every voice: the wake's end"
    assert_sums_hold(once_or_round_game(true, length: 40, kinds: [nil, :organ, :organ]), 190, "a square and two lanes, playing once")
  end

  # A square, wave or noise note that pans reads its side by its row and writes each of its volumes from
  # it (CompactSongs, "Sides and volumes of the console's voices"), as it is written
  # (EffectWakeCost::KEY_WRITE_SIDES), and a note or hit swelling in writes its volumes at the top from
  # it too (KEY_WRITE_FADE_SIDES, KEY_WRITE_DRUM_SWELL_SIDES). Songs of a note a frame on one square and
  # on every voice, their parts on the left and the right by turns, against the same songs from both
  # speakers; and a part swelling in on a square and on the drum, from the right, against it from both:
  # what the voices written take more, timed in bsnes by the phase marks, is each term's to the cycle,
  # and the panned songs key every note no later than the sum.
  def test_panned_square_wave_and_noise_notes_come_within_their_terms
    cost = SNES::EffectWakeCost
    written = ->(game) { wake_phases(game, frames: 130).filter_map { |wake| wake[:voices_written] && (wake[:voices_written] - wake[:looks_done]) }.max }
    [[nil], EVERY_VOICE].each do |kinds|
      plain, panned = WITHOUT_AND_WITH.map { |pans| written.call(switching_songs(kinds, {}, notes: 2, pans: pans)) }
      assert_term ((panned - plain) * cost::CYCLES_A_SAMPLE).round, kinds.size * cost::KEY_WRITE_SIDES, "#{kinds.size} voices: each note's side"
      game = switching_songs(kinds, {}, notes: 2, pans: true)
      bound = cost.from_program(game.program(console: :snes)).key_on / cost::CYCLES_A_SAMPLE.to_f
      assert_operator wake_key_ons(game, frames: 130).map { |keyed| keyed.map(&:first).max }.max, :<=, bound, "#{kinds.size} voices: bsnes's latest key-on against the sum's"
    end
    { nil => cost::KEY_WRITE_FADE_SIDES, noise: cost::KEY_WRITE_DRUM_SWELL_SIDES }.each do |plays, term|
      rises = WITHOUT_AND_WITH.map do |pans|
        plain, rising = WITHOUT_AND_WITH.map { |swells| swell_spans(rising_game(plays, swells, pans: pans))[:written] }
        rising - plain
      end
      assert_term ((rises.last - rises.first) * cost::CYCLES_A_SAMPLE).round, term, "#{plays || :square}: a note swelling in from one side"
    end
  end

  # The sums count what notes that pan add: each voice's side as its note is written, and a swell's.
  def test_the_sums_count_what_panned_square_wave_and_noise_notes_add
    cost = SNES::EffectWakeCost
    sums = ->(game) { cost.from_program(game.program(console: :snes)) }
    plain, panned = WITHOUT_AND_WITH.map { |pans| sums.call(switching_songs(EVERY_VOICE, {}, notes: 2, fades: true, pans: pans)) }
    added = (4 * cost::KEY_WRITE_SIDES) + (2 * cost::KEY_WRITE_FADE_SIDES)
    assert_equal added, panned.key_on - plain.key_on, "every voice, its squares fading and swelling"
    assert_equal added, panned.wake - plain.wake
    plain, panned = WITHOUT_AND_WITH.map { |pans| sums.call(rising_game(:noise, true, pans: pans)) }
    assert_equal cost::KEY_WRITE_SIDES + cost::KEY_WRITE_DRUM_SWELL_SIDES, panned.key_on - plain.key_on, "a drum swelling in"
  end

  # Each piece the music volume adds to a song's recorded parts (SoundProgram, "Recorded parts", relevel_lanes),
  # timed in bsnes as what a game moving the level every pass adds to the same game at a level it never moves:
  # one lane against four, each a held note a frame, so at every wake each lane's note sounding is told the new
  # level and its next made ready at it; flat, shaped, the chip's own beside shaped ones, and panned; at a switch;
  # in the walk; and an effect's recorded event logged there.
  def test_each_piece_of_recorded_parts_at_a_music_volume_comes_within_its_terms
    cost = SNES::EffectWakeCost
    added = lambda do |frames, lanes, **settings, &timed|
      lanes.map { |count| MOVED_AND_STILL.map { |level| timed.call(lane_wakes(relevel_lanes_game(count, level: level, **settings), frames: frames)) }.reduce(:-) }
    end
    framed = ->(wakes) { lanes_frames(wakes).max }
    each_lane = ->(one, four) { (four - one) / 3.0 }
    flat = added.call(120, [1, 4], &framed)
    assert_term flat.first - each_lane.call(*flat), cost::RELEVEL_LANES, "the lanes given a new level, begun and ended"
    assert_term each_lane.call(*flat) - cost::LANE_NOTE_LEVEL, cost::RELEVEL_LANE, "a lane given a new level, its place noted and its note due made ready"
    shaped = added.call(120, [1, 4], envelope: FALLING, &framed)
    assert_term each_lane.call(*shaped) - each_lane.call(*flat), cost::RELEVEL_LANE_SHAPED, "its note due on its first frame"
    chip = added.call(120, [1, 4], envelope: FALLING, chip: CHIP, &framed)
    assert_equal each_lane.call(*shaped), each_lane.call(*chip), "whether the chip shapes the note sounding is not asked before the keys"
    sides = [-0.5, 0.5].map { |pan| each_lane.call(*added.call(120, [1, 4], pan: pan, &framed)) }
    assert_term sides.max - each_lane.call(*flat), cost::RELEVEL_LANE_PAN, "each side of the note due worked out"

    # The places told the new level once the lanes are keyed: looked at one by one where no lane's place holds a
    # note to tell (each lane's note taking its place again), and then each place that holds one.
    told = ->(count, **settings) { dearest_span(lane_wakes(relevel_lanes_game(count, level: true, **settings), frames: 120), :places_relevelling, :places_relevelled) }
    nothing = [1, 4].map { |count| told.call(count) }
    assert_term (nothing.last - nothing.first) / 3.0, cost::RELEVEL_PLACE_LOOKED, "a place looked at, with nothing to tell"
    assert_term nothing.first - cost::RELEVEL_PLACE_LOOKED, cost::RELEVEL_PLACES, "the places looked at, begun and ended"
    each_place = ->(**settings) { (told.call(4, held: true, **settings) - told.call(1, held: true, **settings)) / 3.0 }
    assert_term each_place.call, cost::RELEVEL_PLACE_TOLD, "a place told its note's level"
    assert_term each_place.call(envelope: FALLING) - each_place.call, cost::RELEVEL_PLACE_SHAPED, "its note at its shape's level"
    assert_term each_place.call(envelope: FALLING, chip: CHIP) - each_place.call(envelope: FALLING), cost::RELEVEL_PLACE_CHIP, "whether the chip shapes its note"
    assert_term [-0.5, 0.5].map { |pan| each_place.call(pan: pan) }.max - each_place.call, cost::RELEVEL_PLACE_PAN, "each side worked out"

    finished = ->(wakes) { lanes_finish_span(wakes) }
    assert_term added.call(120, [4], &finished).first / 4.0, cost::LANE_FINISH_LEVEL, "the loudness its part holds kept"
    assert_term (added.call(120, [4], pan: 0.5, &finished).first / 4.0) - cost::LANE_FINISH_LEVEL, cost::LANE_FINISH_PAN, "where it sits kept"
    quiet = [false, true].map { |silent| added.call(120, [4], silent: silent, &finished).first / 4.0 }
    assert_term quiet.last - quiet.first, cost::LANE_FINISH_LEVEL_SILENT, "whether it is heard as a rest"
    shared = [{}, { m: organs(1, length: 3) }].map { |effects| added.call(120, [4], effects: effects, &finished).first / 4.0 }
    assert_term shared.last - shared.first, cost::LANE_FINISH_LEVEL_SHARED, "whether it is an effect's"
    ready = ->(wakes) { dearest_span(wakes, :lanes_preparing, :wake_ended) }
    assert_term added.call(120, [4], &ready).first / 4.0, cost::PREPARE_LEVEL, "its volume register's level looked up"
    assert_term (added.call(120, [4], envelope: FALLING, &ready).first / 4.0) - cost::PREPARE_LEVEL, cost::PREPARE_LEVEL_SHAPED, "its first level kept"

    relevelled = [1, 4].map { |lanes| dearest_span(lane_wakes(relevel_lanes_game(lanes, level: true), frames: 120), :song_relevelling, :song_relevelled) }
    assert_term each_lane.call(*relevelled), cost::LANE_RELEVEL_ENTRY, "a lane's loudness logged in the walk"
    assert_term relevelled.first - each_lane.call(*relevelled), cost::RELEVEL_ENTRIES, "the walk's new level, begun and ended"

    switched = lambda do |lanes, **settings, &timed|
      lanes.map { |count| MOVED_AND_STILL.map { |level| timed.call(lane_wakes(level_switching_game(count, level: level, **settings), frames: 140)) }.reduce(:-) }
    end
    entries = switched.call([1, 4]) { |wakes| lane_log_entries(wakes, voice_parts: 0).max }
    entries.each { |entry| assert_term entry, cost::LANE_ENTRY_LEVEL, "a lane's log entry, its loudness and its listing" }
    unheld = switched.call([1, 4]) { |wakes| dearest_span(wakes, :lanes_releasing, :lanes_released) }
    assert_term each_lane.call(*unheld), cost::LANE_UNHELD, "a lane holding nothing at a switch"
    assert_term unheld.first - each_lane.call(*unheld), cost::LANES_UNHELD, "the lanes holding nothing, begun and ended"
    { {} => 0, { pan: 0.5 } => 0, { envelope: FALLING } => 1, { envelope: FALLING, pan: -0.5 } => 1 }.each do |settings, fields|
      opened = switched.call([4], **settings) { |wakes| dearest_span(wakes, :lanes_opening, :lanes_opened) }.first
      if fields.zero?
        assert_operator opened, :<=, 0, "a loudness's number and a side take the places of the volumes copied in"
      else
        assert_term opened / (4.0 * fields), cost::OPEN_LANE_LEVEL, "#{fields} field of each lane copied in"
      end
    end

    walked = [true, false].map do |level|
      wakes = lane_wakes(level_effect_lanes_game({ m: organs(1, length: 3) }, level: level), frames: 130)
      wakes.flat_map { |wake| wake[:marks].each_cons(2).filter_map { |(phase, from), (_, to)| (to - from - MARK_CYCLES).round if phase == :effect_walking } }.max
    end
    assert_term walked.reduce(:-), cost::LANE_EVENT_WALKED_LEVEL, "an effect's recorded event logged, told apart from a lane's"

    turns = [nil, FALLING].map do |envelope|
      MOVED_AND_STILL.map { |level| effect_lane_turns(lane_wakes(level_effect_lanes_game({ m: organs(2, length: 3) }, level: level, envelope: envelope), frames: 130)).max }.reduce(:-) / 2.0
    end
    assert_term turns.first, cost::LANE_NOTE_LEVEL, "a note taking a place, the level its old note was to be told cleared"
    assert_term turns.last - turns.first, cost::PREPARE_LEVEL_SHAPED, "an effect's recorded note made ready, its shape's first level kept"
  end

  # The notes held are told a music volume that moves every pass after the lanes are keyed (SoundProgram's
  # relevel_places), never before a note taking the place, so each sounds as the interpreter says: lanes whose
  # notes are held or taken again every frame, flat, shaped, the chip's own, and panned.
  def test_a_music_volume_moved_every_pass_sounds_as_the_interpreter_says_for_held_and_retaken_notes
    [true, false].product([{}, { envelope: FALLING }, { envelope: FALLING, chip: CHIP, pan: 0.5 }, { pan: -0.5 }]).each do |held, settings|
      game = relevel_lanes_game(3, level: true, held: held, **settings)
      SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(game.program(console: :snes), frames: 120) }
    end
  end

  # A song of seven shaped recorded parts at a music volume, each panned, the first shaped by the chip's own
  # bytes, over eight places, switched to and from another: what a console's own song of seven parts asks of
  # the wake. The sums are never sooner than bsnes keys the latest note and ends the wake, and they agree with
  # the interpreter's every pass.
  def test_a_song_of_seven_shaped_panned_parts_at_a_music_volume_is_within_its_sums_and_agrees
    game = seven_part_songs_game
    assert_sums_hold(game, 150, "seven parts")
    SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(game.program(console: :snes), frames: 150) }
  end

  # The key-on's sum and the wake's are never sooner than bsnes keys the latest note and ends the wake, for
  # songs of one and four recorded parts at a music volume moved every pass, flat, shaped, panned and the
  # chip's own beside shaped ones, and six flat, walking and switching, and the lanes' frame is within its part
  # of them. Six of every kind at once take longer than a frame, which the wake's sum says too.
  def test_the_sums_are_never_sooner_than_bsnes_for_recorded_parts_at_a_music_volume
    kinds = [{}, { envelope: FALLING }, { pan: 0.5 }, { envelope: FALLING, chip: CHIP, pan: -0.5 }]
    ([1, 4].product(kinds) + [[6, {}]]).each do |lanes, settings|
      named = "#{lanes} lanes #{settings.keys.join(' ')}"
      assert_sums_hold(relevel_lanes_game(lanes, level: true, **settings), 120, "#{named}, walking")
      assert_sums_hold(level_switching_game(lanes, level: true, **settings.except(:chip)), 140, "#{named}, switching")
    end
  end

  # What the sums add for a song's lanes at a music volume is what each term says, and nothing where the game
  # sets no music volume.
  def test_the_sums_count_what_recorded_parts_at_a_music_volume_add
    cost = SNES::EffectWakeCost
    sums = ->(game) { cost.from_program(game.program(console: :snes)) }
    still, moved = [false, true].map { |level| sums.call(relevel_lanes_game(4, level: level)) }
    assert_equal cost::RELEVEL_LANES + (4 * (cost::RELEVEL_LANE + cost::LANE_NOTE_LEVEL)), moved.key_on_parts.last - still.key_on_parts.last
    assert_equal 4 * (cost::PREPARE_LEVEL), moved.places_ahead_cycles - still.places_ahead_cycles
    assert_equal cost::LANES_UNHELD + (4 * cost::LANE_UNHELD), moved.lane_switch_cycles - still.lane_switch_cycles
    told = cost::RELEVEL_PLACES + (4 * (cost::RELEVEL_PLACE_LOOKED + cost::RELEVEL_PLACE_TOLD))
    assert_equal (4 * cost::LANE_FINISH_LEVEL) + told, moved.lanes_finish_cycles([]) - still.lanes_finish_cycles([])
    still, moved = [false, true].map { |level| sums.call(relevel_lanes_game(4, level: level, envelope: FALLING, chip: CHIP, pan: 0.5)) }
    each = cost::RELEVEL_LANE + cost::RELEVEL_LANE_SHAPED + cost::RELEVEL_LANE_PAN
    assert_equal cost::RELEVEL_LANES + (4 * (each + cost::LANE_NOTE_LEVEL)), moved.key_on_parts.last - still.key_on_parts.last
    assert_equal 4 * (cost::PREPARE_LEVEL + cost::PREPARE_LEVEL_SHAPED), moved.places_ahead_cycles - still.places_ahead_cycles
    assert_equal cost::LANES_UNHELD + (4 * (cost::LANE_UNHELD + cost::OPEN_LANE_LEVEL)), moved.lane_switch_cycles - still.lane_switch_cycles
    assert_equal cost::PREPARE_LEVEL_SHAPED + cost::LANE_NOTE_LEVEL, moved.lane_event_cycles - still.lane_event_cycles, "an effect's recorded note"

    # The walk: each lane's entry and its loudness logged, the walk's new level, each note's finish, and an effect's
    # recorded event told apart, in a game of four flat panned lanes beside a note heard as a rest and an effect.
    still, moved = MOVED_AND_STILL.reverse.map { |level| sums.call(relevel_lanes_game(4, level: level, pan: 0.5, silent: true, effects: { m: organs(1, length: 3) })) }
    finish = cost::LANE_FINISH_LEVEL + cost::LANE_FINISH_PAN + cost::LANE_FINISH_LEVEL_SILENT + cost::LANE_FINISH_LEVEL_SHARED
    walk = cost::RELEVEL_ENTRIES + (4 * (cost::LANE_ENTRY_LEVEL + cost::LANE_RELEVEL_ENTRY)) + (5 * finish) + cost::LANE_EVENT_WALKED_LEVEL
    told = cost::RELEVEL_PLACES + (5 * cost::RELEVEL_PLACE_LOOKED) + (4 * (cost::RELEVEL_PLACE_TOLD + cost::RELEVEL_PLACE_PAN))
    assert_equal walk + told, moved.wake_parts[2] - still.wake_parts[2]
  end

  private

  # Two songs of +kinds+ parts (nil a square, :organ a recorded one), +length+ frames of a note a frame,
  # playing once where +plays_once+ and otherwise coming round, named in turn at passes 1, 60, 100 and 140
  # and every pass between. Forty frames long, each ends just as the other is asked at 100 and 140. With
  # +restart+ the second is named from pass 60 on, and stopped and named again at 100 and 140, as it ends.
  def once_or_round_game(plays_once, length:, kinds:, restart: false)
    note = ->(key, at) { Score::Note.new(at: at, key: key, length: 1) }
    part = ->(plays, keys) { Score::Part.new(plays: plays, notes: (0...length).map { |at| note.call(keys[at % 2], at) }) }
    first = Score.new(tempo: 150, length: length, plays_once: plays_once, parts: kinds.map { |plays| part.call(plays, %i[C5 E5]) })
    second = Score.new(tempo: 150, length: length, plays_once: plays_once, parts: kinds.reverse.map { |plays| part.call(plays, %i[D5 F5]) })
    VBlank.game("ONCE OR ROUND", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0 if kinds.include?(:organ)
      songs :music, { first: first, second: second }
      n = 0
      game_loop do
        n += 1
        stop_music if restart && (n == 100 || n == 140)
        if n < 60 || (!restart && n >= 100 && n < 140)
          play_song :"music.first"
        else
          play_song :"music.second"
        end
      end
    end
  end

  # The song's frame in each of +wakes+ of a game with no effects, from the voices written (or the switch
  # logged) to the walk's end, in cycles, its marks taken off; from the first wake that switches songs, so
  # two builds of one game line up wake for wake. Nil for a wake missing either.
  def song_walks_from_first_switch(wakes)
    wakes.drop(wakes.index { |wake| wake[:marks].any? { |phase, _| phase == :switching } }).map do |wake|
      marks = wake[:marks]
      to = marks.index { |phase, _| phase == :walked }
      from = to && marks[0...to].rindex { |phase, _| %i[voices_written switch_logged].include?(phase) }
      (marks[to].last - marks[from].last - (MARK_CYCLES * (to - from))).round if from
    end
  end

  # Two squares, the wave and the noise, each a note of 300 frames on a row past
  # CompactSongs::ROW_LIMIT (a song before it takes the first 230 pitches), the squares' at a volume
  # of their own, so at each way back every part reads its way back, its volume, a long row and a long
  # wait; and where +lane+, a recorded part after them.
  def four_voices_walking_game(lane:)
    VBlank.game("VOICES WALKING", consoles: %i[gba snes]) do
      instrument :short, pcm: [40, -40] * 200, rate: 8000, note: :C4
      song :fill do
        tempo 900
        voice(:run) { 230.times { |i| note 300 + i, :sixteenth } }
      end
      song :walk do
        tempo 48 # a whole of 300 frames
        voice(:a) { note 700, :whole, volume: 9 }
        voice(:b) { note 710, :whole, volume: 9 }
        voice(:c, plays: :sine) { note 720, :whole }
        voice(:d, plays: :noise) { note 730, :whole }
        voice(:r, plays: :short) { note :C4, :whole } if lane
      end
      game_loop { play_song :walk }
    end
  end

  # A song of the voices +first+ (nil for a square, or what it plays) for the first passes, so the
  # voices are first taken in that order, and then a song of the parts +kinds+, each at its dearest as
  # #four_voices_walking_game's; and where +lane+, a recorded part after them.
  def late_voices_walking_game(first, kinds, lane:)
    VBlank.game("LATE VOICES WALKING", consoles: %i[gba snes]) do
      instrument :short, pcm: [40, -40] * 200, rate: 8000, note: :C4
      song :fill do
        tempo 900
        voice(:run) { 230.times { |i| note 300 + i, :sixteenth } }
      end
      song :first do
        tempo 900
        first.each_with_index do |plays, i|
          plays ? voice(:"v#{i}", plays: plays) { note 300, :sixteenth } : voice(:"v#{i}") { note 300, :sixteenth }
        end
      end
      song :walk do
        tempo 48 # a whole of 300 frames
        kinds.each_with_index do |plays, i|
          plays ? voice(:"v#{i}", plays: plays) { note 700 + i, :whole } : voice(:"v#{i}") { note 700 + i, :whole, volume: 9 }
        end
        voice(:r, plays: :short) { note :C4, :whole } if lane
      end
      n = 0
      game_loop do
        n += 1
        if n < 40
          play_song :first
        else
          play_song :walk
        end
      end
    end
  end

  # The song's frame in +wake+'s walk, from its mark of +from+ to the walk's end, in cycles, its marks
  # taken off; nil for a wake that switches songs or makes no such mark.
  def walk_frame(wake, from)
    marks = wake[:marks]
    return if marks.any? { |phase, _| phase == :switching }

    first = marks.index { |phase, _| phase == from } or return
    last = marks.index { |phase, _| phase == :walked } or return
    (marks[last].last - marks[first].last - (MARK_CYCLES * (last - first))).round
  end

  # A square of 230 pitches, a note a frame, so every lane's row is past CompactSongs::ROW_LIMIT; and
  # +lanes+ lanes each a note of 300 frames of a recording that runs out in a few, on one pitch, so at
  # each way back every place is free and every lane looks through the places, the last finding the
  # last; and each place runs out on the same frame. With +effects+ (a Score each, by name), each is
  # asked on every pass; +envelope+ is the recording's, and +pan+ the lanes'. With +silent+, a song never
  # played has a note at a volume of nought.
  def lanes_walking_game(lanes, effects: nil, envelope: nil, pan: nil, silent: false)
    VBlank.game("LANES WALKING", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, effects if effects
      instrument :short, pcm: [40, -40] * 200, rate: 8000, note: :C4, envelope: envelope
      song :walk do
        tempo 900 # a sixteenth a frame
        voice(:run) do
          230.times { |i| note 300 + i, :sixteenth }
          70.times { rest :sixteenth }
        end
        lanes.times { |lane| voice(:"lane#{lane}", plays: :short) { pan(pan) if pan; note :C4, :sixteenth } }
      end
      song(:quiet) { voice(:hushed, plays: :short) { note :D4, :sixteenth, volume: 0 } } if silent
      game_loop do
        play_song :walk
        effects&.each_key { |name| sfx.play name }
      end
    end
  end

  # A song of 3 or 5 recorded lanes, each playing a note on every +lanes+th frame and resting
  # between, the lane after the one before: one lane plays a frame and the next is read ahead.
  def staggered_lanes_game(lanes)
    VBlank.game("STAGGERED LANES", consoles: %i[gba snes]) do
      instrument :short, pcm: [40, -40] * 200, rate: 8000, note: :C4
      song :walk do
        tempo 900 # a sixteenth a frame
        lanes.times do |lane|
          voice(:"lane#{lane}", plays: :short) do
            rest(%i[sixteenth eighth dotted_eighth quarter].fetch(lane - 1)) if lane.positive? # lane sixteenths, in one rest
            12.times do
              note :C4, :sixteenth
              rest(lanes == 3 ? :eighth : :quarter) # lanes - 1 sixteenths, one rest
            end
          end
        end
      end
      game_loop do
        play_song :walk
      end
    end
  end

  # A game of +effects+ (a Score each, by name), each asked on the passes +asked+ gives it, the first
  # of every so many, and a song of a lane resting every other quarter at the lowest rank. Their
  # recording is shaped by +envelope+ where given.
  def effect_lanes_game(effects, asked, envelope: nil)
    VBlank.game("EFFECT LANES", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, effects
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      instrument :flat, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      song :tune do
        tempo 900
        voice(:r, plays: :organ) do
          note :C4, :quarter
          rest :quarter
        end
      end
      tick = 0
      game_loop do
        tick += 1
        play_song :tune
        asked.each { |name, (at, every)| sfx.play(name) if tick % every == at }
      end
    end
  end

  # A song of one lane at rank +song+, a note every other frame, and an effect of one recorded part at rank
  # +effect+, three notes of which fall on the lane's.
  def tune_beside_an_effect_game(song, effect)
    every_other = ->(count) { Array.new(count) { |at| Score::Note.new(at: at * 2, key: at.even? ? :C4 : :E4, length: 2) } }
    part = ->(count) { [Score::Part.new(plays: :organ, notes: every_other.call(count))] }
    VBlank.game("BESIDE", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, { m: Score.new(tempo: 225, priority: effect, parts: part.call(3)) }
      instrument :organ, pcm: [40, -40] * 20, rate: 8000, note: :C4
      songs(:tune, { run: Score.new(tempo: 225, length: 40, priority: song, parts: part.call(20)) })
      n = 0
      play_song :"tune.run"
      game_loop do
        n += 1
        n = 0 if n == 13
        sfx.play :m if n == 5
      end
    end
  end

  # Eight effects of a held organ's note each, shaped by +envelope+ where given, so every place holds
  # one, and then one of +count+ notes ranked over them, whose parts and theirs cut their own notes
  # where +cuts+.
  def full_places_game(count, envelope, cuts: false)
    held = (0...8).to_h { |number| [:"h#{number}", organs(1, length: 4_000, cuts_own_notes: cuts)] }
    effect_lanes_game(held.merge(m: organs(count, length: 9, priority: 9, cuts_own_notes: cuts)),
                      held.transform_values { [1, 40] }.merge(m: [35, 40]), envelope: envelope)
  end

  # +cycles+ spent in bsnes come within +term+, and the term is no more than they cost: at nine tenths
  # it would not hold them.
  def assert_term(cycles, term, named)
    assert_operator cycles, :<=, term, "#{named}, in cycles, against its terms"
    assert_operator cycles, :>, term * 9 / 10, "#{named}: its terms are no more than it costs"
  end

  # On a timer, a blank's work on the places runs where a wake starts or the program waits (SoundProgram, "blank_mixed"), so
  # a blank can fall just before a wake and the wake's sum holds it (EffectWakeCost#blank_work_cycles). Timed in bsnes
  # by the program's phase marks, eight places each running out and sounding again: one blank's owed work comes within its
  # terms with no shape, and a blank counted as the program sees it within BLANK_COUNTED. With a shape, the dearest step
  # (a note coming down to its sustain) is not reached by the game whose places run out, which the pieces' tests above
  # pin apart, so the whole is held to its terms from above and to four fifths of them from below.
  public def test_a_blanks_work_on_the_places_on_a_timer_comes_within_its_terms
    cost = SNES::EffectWakeCost
    flat = timer_lanes_game(nil)
    wakes = lane_wakes(flat, frames: 300)
    flat_cost = cost.from_program(flat.program(console: :snes))
    assert_term dearest_span(wakes, :blank_mixing, :blank_mixed), flat_cost.blank_mixed_cycles, "one blank's work on the places"
    assert_term dearest_span(wakes, :blank_counting, :blank_counted), cost::BLANK_COUNTED, "a blank counted"

    shaped = timer_lanes_game(FALLING)
    shaped_cost = cost.from_program(shaped.program(console: :snes))
    stepping = dearest_span(lane_wakes(shaped, frames: 300), :blank_mixing, :blank_mixed)
    assert_operator stepping, :<=, shaped_cost.blank_mixed_cycles, "one blank's work with a shape, in cycles, against its terms"
    assert_operator stepping, :>, shaped_cost.blank_mixed_cycles * 8 / 10, "one blank's work with a shape: its terms are no more than it costs"
  end

  # The check for work owed (BLANK_OWED_ROUND), from the call where a wake starts or the program waits to its return, with
  # one blank's work done between, less that work (SoundProgram's marks around it and the work's own two marks): what the
  # check costs around a blank's work, in cycles.
  def owed_check_rounds(wakes)
    wakes.flat_map do |wake|
      marks = wake[:marks]
      marks.each_index.filter_map do |at|
        next unless marks[at].first == :blank_owing

        inner = marks[at + 1..].take_while { |phase, _| phase != :blank_owed }
        next unless inner.map(&:first) == %i[blank_mixing blank_mixed]

        ended = marks[at + 3]
        (ended.last - marks[at].last - MARK_CYCLES - (inner.last.last - inner.first.last - MARK_CYCLES) - (2 * MARK_CYCLES)).round
      end
    end
  end

  # Timed in bsnes by the program's marks, the check for work owed comes within BLANK_OWED_ROUND (and not within nine tenths
  # of it, so the term cannot be left at nought).
  public def test_the_check_for_work_owed_on_a_timer_comes_within_its_term
    rounds = owed_check_rounds(lane_wakes(timer_lanes_game(nil), frames: 300))

    refute_empty rounds, "a wake that found one blank's work owed"
    assert_term rounds.max, SNES::EffectWakeCost::BLANK_OWED_ROUND, "the check for work owed"
  end

  # Eight lanes each sounding six notes of a recording that runs out in a few frames, on a sound driver's timer, the
  # recording's notes with +envelope+'s shape (nil for none).
  def timer_lanes_game(envelope)
    song = VBlank::Audio::Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: false, priority: 5,
                                    parts: Array.new(8) do
                                      VBlank::Audio::Score::Part.new(plays: :organ, envelope: envelope,
                                                                     notes: (0...6).map { |i| VBlank::Audio::Score::Note.new(at: i * 16, key: :C4, length: 12) })
                                    end)
    VBlank.game("TIMER LANES", consoles: %i[snes]) do
      screen :bitmap
      sound_driver interrupts_per_second: Rational(8000, 96)
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4
      music = songs :music, [song]
      count = 0
      game_loop do
        music.play 0 if count == 3
        count = count + 1
        wait_vblank
      end
    end
  end

  # Two songs of eight held organs, switched every forty passes, beside +effects+ (a Score each, by name).
  def eight_lanes_switching_game(effects)
    VBlank.game("EIGHT LANES", consoles: %i[gba snes]) do
      sound_effects :sfx, effects unless effects.empty?
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      %i[a b].each do |name|
        song name do
          tempo 450
          8.times { |lane| voice(:"v#{lane}", plays: :organ) { note :C4, :whole } }
        end
      end
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 80
        if n < 40
          play_song :a
        else
          play_song :b
        end
      end
    end
  end

  # The walk of the effect in rank place +effect+ of +game+ at the wake it ends, in cycles, +lasting+ frames
  # after its start, the dearest of its walks.
  def end_walk(game, effect:, lasting:)
    walks = effect_walks(game, effect)
    walks.fetch(walks.index(walks.max) + lasting)
  end

  # The walk of the effect in rank place +effect+ of +game+ at each wake, in cycles.
  def effect_walks(game, effect)
    lane_wakes(game, frames: 130).map do |wake|
      spans = wake[:marks].each_cons(2).filter_map { |(phase, from), (_, to)| (to - from - MARK_CYCLES).round if phase == :effect_walking }
      spans.fetch(effect, 0)
    end
  end

  # A Score of +count+ recorded parts of +plays+, each a held organ's note of +length+ frames at its start, after a
  # note the same length on each voice of +beside+. +pan+ is the recorded parts'.
  def organs(count, length:, beside: [], plays: :organ, pan: nil, **settings)
    note = ->(key) { [Score::Note.new(at: 0, key: key, length: length)] }
    parts = beside.map { |plays| plays ? Score::Part.new(plays: plays, notes: note.call(:E5)) : Score::Part.new(notes: note.call(:E5)) }
    Score.new(tempo: 150, **settings, parts: parts + Array.new(count) { Score::Part.new(plays: plays, pan: pan, notes: note.call(:C4)) })
  end

  # A song of +lanes+ lanes of an organ shaped by +envelope+, each a note every other frame, on a row past
  # CompactSongs::ROW_LIMIT, so every place holds a note, most falling away.
  def shaped_lanes_game(lanes, envelope)
    VBlank.game("SHAPED LANES", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      song :fill do
        tempo 900
        voice(:run, plays: :organ) { 230.times { |i| note 300 + i, :sixteenth } }
      end
      song :walk do
        tempo 450
        lanes.times { |lane| voice(:"lane#{lane}", plays: :organ) { 8.times { |i| note 700 + i, :sixteenth } } }
      end
      game_loop { play_song :walk }
    end
  end

  # A song of one lane of an organ shaped by +envelope+ and a frame long, so every frame it reads its way
  # back, its volume and a row past CompactSongs::ROW_LIMIT, and every other place holds a note of it
  # falling away. With +chip+, a recording the sound chip shapes by those bytes plays in the other song,
  # and with +beside+ a part on each voice of the console's, which leaves recordings four; +effects+ (a Score each, by name) are never asked,
  # and +pan+ is the lane's, and +volume+ its note's own.
  def lone_lane_game(envelope, chip: nil, beside: false, effects: {}, pan: nil, volume: nil)
    VBlank.game("LONE LANE", consoles: %i[gba snes]) do
      sound_effects :sfx, effects unless effects.empty?
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      instrument :chip, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: chip if chip
      song :fill do
        tempo 900
        voice(:run, plays: :organ) { 230.times { |i| note 300 + i, :sixteenth } }
        EVERY_VOICE.each_with_index { |kind, at| voice(:"v#{at}", **(kind ? { plays: kind } : {})) { note :C4, :sixteenth } } if beside
        voice(:chip, plays: :chip) { note :C4, :sixteenth } if chip
      end
      song :walk do
        tempo 900
        voice(:lane, plays: :organ) { pan(pan) if pan; note 700, :sixteenth, volume: volume }
      end
      game_loop { play_song :walk }
    end
  end

  # A song of one lane of a shaped organ, a note struck and the next (which +glides+) each a frame, so
  # every place holds a note of it falling away; its recording goes round where it +holds+ and else
  # plays once, and is +samples+ long. With +round+, the time round is the second note alone, at a volume
  # of its own where it glides. +pan+ is the lane's, and a glide's own with
  # +round+; +shape+ is the organ's. With +silent+, a song never played has a note at a volume of nought.
  def gliding_lane_game(glides:, holds:, round: false, samples: 6000, pan: nil, silent: false, shape: { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.6 })
    note = ->(at, hz, **settings) { Score::Note.new(at: at, hz: hz, length: 1, **settings) }
    second = note.call(1, 720, **(glides ? { glides: true, **(round ? { volume: 6, pan: pan } : {}) } : {}))
    tune = Score.new(tempo: 150, length: 2, loop_from: round ? 1 : 0, parts: [Score::Part.new(plays: :organ, pan: pan, notes: [note.call(0, 700), second])])
    VBlank.game("GLIDING LANE", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * (samples / 2), rate: 8000, note: :C4, envelope: shape, **(holds ? { holds_from: 0 } : {})
      song :fill do
        tempo 900
        voice(:run, plays: :organ) { 230.times { |i| note 300 + i, :sixteenth } }
      end
      songs(:tune, { bend: tune })
      song(:quiet) { voice(:hushed, plays: :organ) { |hushed| hushed.note :D4, :sixteenth, volume: 0 } } if silent
      game_loop { play_song :"tune.bend" }
    end
  end

  # A song of one lane, a note of +held+ frames and one that glides past its end, on a recording played once
  # of +samples+ at +rate+, a whole number of frames, so its samples left come to nothing exactly.
  def walked_out_game(samples, rate:, held:)
    notes = [Score::Note.new(at: 0, key: :C4, length: held), Score::Note.new(at: held, key: :C5, length: 5, glides: true)]
    tune = Score.new(tempo: 150, length: held + 5, loop_from: 0, parts: [Score::Part.new(plays: :long, notes: notes)])
    VBlank.game("WALKED OUT", consoles: %i[gba snes]) do
      instrument :long, pcm: [20, -20] * (samples / 2), rate: rate, note: :C4
      songs(:tune, { out: tune })
      game_loop { play_song :"tune.out" }
    end
  end

  # Two songs of +lanes+ lanes of an organ shaped by +envelope+ and +squares+ squares, switched every thirty
  # passes, each lane a note every other frame on a row past CompactSongs::ROW_LIMIT, so every place
  # holds a note, most falling away. +pan+ is every lane's.
  def shaped_songs_game(lanes, envelope, squares: 0, pan: nil)
    VBlank.game("SHAPED SONGS", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      song :fill do
        tempo 900
        voice(:run, plays: :organ) { 230.times { |i| note 300 + i, :sixteenth } }
      end
      %i[a b].each_with_index do |name, at|
        song name do
          tempo 900
          squares.times { |square| voice(:"v#{square}") { [300 + (at * 10), 400].each { |hz| note hz, :sixteenth } } }
          lanes.times do |lane|
            voice(:"l#{lane}", plays: :organ) do
              pan(pan) if pan
              note 700 + at, :eighth
              note 800 + at, :eighth
            end
          end
        end
      end
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 60
        if n < 30
          play_song :a
        else
          play_song :b
        end
      end
    end
  end

  # Eight lanes of an organ shaped by +envelope+ and panned to +pan+, a long note and a rest each together, so every place's note
  # comes down to its sustain on one frame.
  def holding_lanes_game(envelope, pan: nil)
    VBlank.game("HOLDING LANES", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      song :rests do
        tempo 450
        8.times do |lane|
          voice(:"l#{lane}", plays: :organ) do
            pan(pan) if pan
            note :C4, :whole
            rest :half
          end
        end
      end
      game_loop { play_song :rests }
    end
  end

  # Two songs of eight lanes, seven of a recording that sounds flat out and one of a shaped one, switched
  # every forty passes: each switch lets eight held places go.
  def flat_lanes_switching_game
    VBlank.game("FLAT LANES", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: { release: 0.1 }
      instrument :flat, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      %i[a b].each do |name|
        song name do
          tempo 450
          8.times { |lane| voice(:"v#{lane}", plays: lane.zero? ? :organ : :flat) { note :C4, :whole } }
        end
      end
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 80
        if n < 40
          play_song :a
        else
          play_song :b
        end
      end
    end
  end

  # Each turn an effect takes in the lanes' frame in +wakes+ (SoundProgram's play_effect_lanes), in
  # cycles, its mark taken off.
  def effect_lane_turns(wakes)
    wakes.flat_map do |wake|
      wake[:marks].each_cons(2).filter_map { |(phase, from), (_, to)| (to - from - MARK_CYCLES).round if phase == :lane_effect }
    end
  end

  # Lanes holding a looping organ, switched every twenty passes between a song of the 230-pitch
  # square, its lanes' rows past CompactSongs::ROW_LIMIT and a long wait after each, and a song of the
  # lanes alone: each switch lets every place go, each held. +pan+ is the lanes'.
  def lanes_switching_game(lanes, envelope: nil, pan: nil)
    VBlank.game("LANES SWITCHING", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      song :a do
        tempo 900
        voice(:run) do
          230.times { |i| note 300 + i, :sixteenth }
          70.times { rest :sixteenth }
        end
        lanes.times { |lane| voice(:"a#{lane}", plays: :organ) { pan(pan) if pan; note :C4, :sixteenth } }
      end
      song :b do
        tempo 450
        lanes.times { |lane| voice(:"b#{lane}", plays: :organ) { pan(pan) if pan; note :E4, :whole } }
      end
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 40
        if n < 20
          play_song :a
        else
          play_song :b
        end
      end
    end
  end

  # Each wake of +game+ over +frames+ frames, built with the phase marks and played whatever the
  # bound says: its phases' marks in order, each [its name, its cycles from its blank's first word],
  # under :marks, and its key-ons' samples from that word under :keys.
  def lane_wakes(game, frames:)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      SNES::EffectWakeCost.passing_over { game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten
      blanks = writes.select { |write| write.chip == :port && write.address == PORT_ZERO }
                     .chunk_while { |before, after| after.sample - before.sample < FRAME_SAMPLES / 2 }.map { |words| words.first.sample }
      of_blank = ->(write) { blanks.select { |blank| blank <= write.sample }.max }
      keys = writes.select { |write| write.chip == :dsp && write.address == KEY_ON && write.value.positive? && write.sample >= blanks.first }
                   .group_by(&of_blank)
      writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK && write.sample >= blanks.first && write.sample < blanks.last }
            .group_by(&of_blank)
            .map do |blank, marks|
              { marks: marks.map { |mark| [phases.fetch(mark.value), (mark.sample - blank) * SNES::EffectWakeCost::CYCLES_A_SAMPLE] },
                keys: keys.fetch(blank, []).map { |write| write.sample - blank } }
            end
    end
  end

  # Each span of +wakes+ from a mark of +from+ to the next mark, where that is +to+, in cycles, the
  # mark's own taken off.
  def lane_spans(wakes, from, to)
    wakes.flat_map do |wake|
      wake[:marks].each_cons(2).filter_map { |(phase, at), (after, later)| (later - at - MARK_CYCLES).round if phase == from && after == to }
    end
  end

  # The dearest span of +wakes+ from a mark of +from+ to one of +to+ after it, in cycles (#lane_spans).
  def dearest_span(wakes, from, to) = lane_spans(wakes, from, to).max

  # Each of the song's lanes' turns in +wakes+, in cycles, its mark taken off: from its mark to the next
  # lane's, or to the turns' end less +ended+, what ends them past the last.
  def lane_turns(wakes, ended: LANE_TURNS_END)
    lane_spans(wakes, :lane_walking, :lane_walking) + lane_spans(wakes, :lane_walking, :lane_walked).map { |spent| spent - ended }
  end

  # What follows the lanes' key-ons at once in each of +wakes+, in cycles, its marks taken off, and the places told
  # the new level (SoundProgram's relevel_places) left out where there is one: from the lanes keyed to their log
  # entries and places set.
  def lanes_finish_span(wakes)
    wakes.filter_map do |wake|
      marks = wake[:marks]
      from = marks.index { |phase, _| phase == :lanes_keyed }
      to = marks.index { |phase, _| phase == :lanes_finished }
      next unless from && to

      begun = marks.index { |phase, _| phase == :places_relevelling }
      ended = marks.index { |phase, _| phase == :places_relevelled }
      told = begun && ended ? marks[ended].last - marks[begun].last - MARK_CYCLES : 0
      (marks[to].last - marks[from].last - (MARK_CYCLES * (to - from)) - told).round
    end.max
  end

  # The lanes' frame in each of +wakes+ (SoundProgram's play_lanes), in cycles, its marks taken off: from
  # the voices written to the lanes keyed on.
  def lanes_frames(wakes)
    wakes.filter_map do |wake|
      marks = wake[:marks]
      from = marks.index { |phase, _| phase == :voices_written }
      to = marks.index { |phase, _| phase == :lanes_keyed }
      (marks[to].last - marks[from].last - (MARK_CYCLES * (to - from))).round if from && to
    end
  end

  # A game of more than 256 rows reads each note's row through a pointer, which costs more than
  # the tables a smaller game's fields are read from (SoundProgram::LanesAt#split_rows?). Four
  # lanes finishing and being made ready cost that much more in bsnes in a game of 260 rows than
  # of 240, which the sums take for it (EffectWakeCost#most_rows).
  public def test_a_game_of_more_than_256_rows_is_summed_for_its_pointer_and_one_of_fewer_for_its_tables
    cost = SNES::EffectWakeCost
    tabled, pointed = [60, 65].map { |keys| recorded_rows_game(keys) }
    most = [tabled, pointed].map { |game| cost.most_rows(VBlank::IR::Tunes.declared_songs(game.program(console: :snes))) }
    assert_operator most.first, :<=, SNES::CompactSongs::TABLED_ROWS, "the most rows of the game of 240"
    assert_operator most.last, :>, SNES::CompactSongs::TABLED_ROWS, "the most rows of the game of 260"
    walks = [tabled, pointed].map { |game| lane_wakes(game, frames: 400) }
    spans = ->(from, to) { walks.map { |wakes| dearest_span(wakes, from, to) } }
    finished, ready = spans.call(:lanes_keyed, :lanes_finished), spans.call(:lanes_preparing, :wake_ended)
    assert_term finished.first, cost::LANES_FINISH + (4 * cost::LANE_FINISH_NOTE), "four lanes finished, rows by tables"
    assert_term finished.last, cost::LANES_FINISH + (4 * (cost::LANE_FINISH_NOTE + cost::LANE_FINISH_NOTE_POINTER)), "four lanes finished, rows by pointer"
    assert_term ready.last - ready.first, 4 * cost::PREPARE_LANE_POINTER, "four lanes' rows made ready through a pointer"
    sums = [tabled, pointed].map { |game| cost.from_program(game.program(console: :snes)) }
    # The four lanes play on one frame and are read ahead on the one before, so no wake has both:
    # the dearest wake is the one where they play, which takes the pointer's finish and not its
    # read-ahead.
    assert_operator sums.last.wake - sums.first.wake, :>=, 4 * cost::LANE_FINISH_NOTE_POINTER, "the sums"
  end

  # +game+'s key-on's sum and wake's sum are never sooner than bsnes keys its latest note and ends its
  # dearest wake over +frames+ frames, and its lanes' frame is never dearer than its part of them; and
  # where the bound admits it, every note is keyed within the budget.
  def assert_sums_hold(game, frames, named)
    sample = SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
    cost = SNES::EffectWakeCost.from_program(game.program(console: :snes))
    wakes = lane_wakes(game, frames: frames)
    latest = wakes.filter_map { |wake| wake[:keys].max }.max
    ended = wakes.filter_map { |wake| wake[:marks].find { |phase, _| phase == :wake_ended }&.last }.max / sample
    assert_operator latest, :<=, cost.key_on / sample, "#{named}: the latest key-on, in samples"
    assert_operator ended, :<=, cost.wake / sample, "#{named}: the wake's end, in samples"
    assert_operator lanes_frames(wakes).max, :<=, cost.key_on_parts.last, "#{named}: the lanes' frame, in cycles"
    assert_operator latest, :<=, KEY_ON_SAMPLES, "#{named}: admitted, so within the budget" if cost.fits?
  end

  # Each lane's entry in the song's walk order in +wakes+, in cycles, its mark taken off: the log
  # entry its frame kept, logged (SoundProgram's write_lane_log), from its walk_entry mark to the next or
  # the walk's end, the song's first +voice_parts+ entries left out.
  def lane_log_entries(wakes, voice_parts: 1)
    ends = %i[walk_entry walked]
    wakes.flat_map do |wake|
      marks = wake[:marks]
      entries = marks.each_index.select { |at| marks[at].first == :walk_entry && ends.include?(marks[at + 1]&.first) }
      entries.drop(voice_parts).map { |at| (marks[at + 1].last - marks[at].last - MARK_CYCLES).round }
    end
  end

  # The shapes the key-on's sum is dearest for, each [a maker of +count+ effects, whether the song
  # has a second square, how often they are asked in passes]: each effect its own group's, one
  # note at its start, or at its third frame, so its first step is empty; and the same of no group;
  # asked again while each sounds, so each ask cuts its group's pending one off; and one part with
  # a second note later. An effect of four parts, a note on each, is held to bsnes as a song
  # switches instead (test_the_key_on_sum_is_never_sooner_than_bsnes_keys_the_note_at_a_song_switch),
  # and one over a song of every voice at a music volume too
  # (test_a_song_of_every_voice_and_an_effect_fits_with_and_without_a_music_volume).
  def edge_shapes
    {
      "each its own group's, a note" => [->(count) { grouped(count, 0) }, true, 80],
      "each its own group's, a note at frame 3" => [->(count) { grouped(count, 3) }, true, 80],
      "of no group, a note at frame 3" => [->(count) { (0...count).to_h { |n| [:"e#{n}", Score.new(tempo: 150, parts: [note_at(3)])] } }, true, 80],
      "each its own group's, cut off as it is asked again" => [->(count) { (0...count).to_h { |n| [:"g#{n}", one(:E5, group: :"grp#{n}", priority: 1, length: 30)] } }, true, 12],
      "of one part, a note and another later" => [->(count) { staggered(count, [nil]) }, true, 80]
    }
  end

  # +count+ effects, each its own group's, a note at frame +at+.
  def grouped(count, at) = (0...count).to_h { |n| [:"g#{n}", Score.new(tempo: 150, group: :"grp#{n}", priority: 1, parts: [note_at(at)])] }

  def note_at(at) = Score::Part.new(notes: [Score::Note.new(at: at, key: :C4)])

  # The most effects the bound admits, of +make+'s shape, and that it refuses one more.
  def edge_of(make, second, every)
    fits = ->(count) { SNES::EffectWakeCost.from_program(game_over_two_squares(make.call(count), every: every, second: second).program(console: :snes)).fits? }
    edge = (1..48).take_while { |count| fits.call(count) }.last
    refute_nil edge, "one effect fits"
    refute fits.call(edge + 1), "one more than #{edge} does not fit"
    edge
  end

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
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        asked.each { |name| sfx.play name } if pass % every == 0
      end
    end
  end

  # Two songs of a part of each of +kinds+ (nil for a square), each a note every frame, switched
  # every thirty passes, and +effects+ asked on each switch's pass; at a music volume of 80 where
  # +levels+. Each part has +notes+ notes, so a song of two turns back to its start every other
  # note, and where +steps+ its square notes wobble and step their shapes and its wave notes wobble;
  # +steps+ may instead list the parts, by their places, that do. Where +apart+, the second song's
  # parts are the first's in the other order, an eighth long and at a volume of their own, so each
  # byte of its opening differs from the first's, a switch's dearest (SoundProgram#opening_bytes);
  # and where +holds+, the song is held ten passes after each switch and let go ten passes later;
  # and where +fades+, its square notes swell in and fade out by turns, an envelope byte each;
  # and where +slides+, its first square's notes slide down and up by turns, with no vibrato, or
  # where it is :every_other, every other note slides up and the rest hold; and where +pans+, its
  # parts play from the left and the right by turns.
  # With +volumes+, each wave and noise note names a volume, and the sound driver names a timer.
  def switching_songs(kinds, effects, levels: false, notes: 32, steps: false, apart: false, holds: false, fades: false, slides: false, pans: false,
                      volumes: false)
    wobble = { depth: 15, speed: 1, after: 0 }
    stepped = steps == true ? kinds.each_index.to_a : Array(steps)
    faded = lambda do |plays, first, i|
      said = plays.nil? && fades ? (i.even? ? { swell: :fast } : { decay: :fast }) : {}
      next said unless first && slides
      next(i.even? ? said.merge(slide_up: :fast) : said) if slides == :every_other

      said.merge(i.even? ? { slide_down: :fast } : { slide_up: :fast }, vibrato: :none)
    end
    VBlank.game("SWITCHES", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: Rational(8000, 133) if volumes
      other = apart ? [kinds.reverse, :eighth, 9] : [kinds, :sixteenth, nil]
      { tune: [%i[C5 E5], kinds, :sixteenth, nil], other: [%i[D5 F5], *other] }.each do |name, (keys, played, length, loudness)|
        song name do
          tempo 900
          played.each_with_index do |plays, n|
            stepping = { nil => { vibrato: wobble, duty: %i[eighth half] }, sine: { vibrato: wobble } }.fetch(plays, {})
            voice(:"part#{n}", plays: plays) do
              volume loudness if loudness
              pan(n.even? ? :left : :right) if pans
              named = ->(i) { volumes && plays ? { volume: i.even? ? 6 : 9 } : {} }
              notes.times { |i| note(keys[i % 2], length, **(stepped.include?(n) ? stepping : {}), **faded.call(plays, n == played.index(nil), i), **named.call(i)) }
            end
          end
        end
      end
      sfx = sound_effects(:sfx, effects) unless effects.empty?
      music_volume 80 if levels
      pass = 0
      game_loop do
        pass += 1
        if pass % 60 < 30
          play_song :tune
        else
          play_song :other
        end
        effects.each_key { |name| sfx.play name if pass % 30 == 0 }
        hold_music if holds && pass % 30 == 10
        release_music if holds && pass % 30 == 20
      end
    end
  end

  # +effects+ with no song, every one asked every +every+ passes.
  def quiet_game(effects, every:)
    VBlank.game("QUIET", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass % every == 0
      end
    end
  end

  # A song under +effects+, every one of +asked+ asked, in that order, every +every+ passes.
  def asking(effects, asked, every:)
    VBlank.game("ASKS", consoles: %i[gba snes]) do
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = 0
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
    first = effects.keys.first(48)
    second_part = effects.keys.drop(48).first(48)
    rest = effects.keys.drop(96)
    VBlank.game("ASK VOICES", consoles: %i[gba snes]) do
      song :tune do
        tempo 900
        voice(:lead) { 32.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
        voice(:second) { 32.times { |i| note(i.even? ? :G4 : :A4, :sixteenth) } } if second
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        # In parts: a loop over very many is built as the game's own, and `play` takes a name.
        first.each { |name| sfx.play name if pass % every == asked_at.fetch(name, 0) }
        second_part.each { |name| sfx.play name if pass % every == asked_at.fetch(name, 0) }
        rest.each { |name| sfx.play name if pass % every == asked_at.fetch(name, 0) }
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

  # Each wake's phases over +frames+ frames of +game+, built with the sound program's phase marks
  # (SoundProgram.marking_phases) and played on the program whatever the bound says: for each wake
  # that ends, the phases it reached (SoundProgram::PHASES) by name, each in samples from its blank's
  # first word to the sound unit (the last where a phase is reached more than once), and under
  # :marks every phase reached, in order, as [its name, its samples] pairs; the wakes found as
  # #wake_key_ons finds them.
  def wake_phases(game, frames:)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      SNES::EffectWakeCost.passing_over { game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten # past the sound unit being sent its program
      blanks = writes.select { |write| write.chip == :port && write.address == PORT_ZERO }
                     .chunk_while { |before, after| after.sample - before.sample < FRAME_SAMPLES / 2 }.map { |words| words.first.sample }
      writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK && write.sample >= blanks.first && write.sample < blanks.last }
            .group_by { |write| blanks.select { |blank| blank <= write.sample }.max }
            .map { |blank, marks| marks.to_h { |mark| [phases.fetch(mark.value), mark.sample - blank] }.merge(marks: marks.map { |mark| [phases.fetch(mark.value), mark.sample - blank] }) }
            .select { |wake| wake.key?(:wake_ended) }
    end
  end

  # #wake_phases for a game whose sound driver names a timer, whose wakes keep no step with the
  # blanks: each wake's marks up to its end, in samples from its first.
  def timer_wake_phases(game, frames:)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      SNES::EffectWakeCost.passing_over { game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten
      marks = writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK }.map { |mark| [phases.fetch(mark.value), mark.sample] }
      # The first of them may begin part way through a wake, and the last may not have ended.
      marks.slice_after { |phase, _| phase == :wake_ended }.to_a[1..]
           .select { |wake| wake.last.first == :wake_ended }
           .map { |wake| wake.map { |phase, sample| [phase, sample - wake.first.last] } }
           .map { |wake| wake.to_h.merge(marks: wake) }
    end
  end

  # The dearest wake's marks of +game+ (the one whose asks took longest to decide, or the one that
  # decided +named+'s ask), built with the phase marks and played whatever the bound says.
  def decide_wake(game, named = nil)
    wakes = wake_phases(game, frames: 60)
    return wakes.max_by { |wake| wake[:decided] - wake[:deciding] } unless named

    wakes.select { |wake| wake[:group_deciding] }.max_by { |wake| wake[:marks].count { |phase, _| phase == :group_deciding } == 1 ? wake[:decided] : 0 }
  end

  # +wake+'s asks decided, in cycles, every mark's own taken off.
  def decide_cycles(wake)
    ((wake[:decided] - wake[:deciding] - ((marks_inside(wake, :deciding, :decided) + 1) * MARK_SAMPLES)) *
      SNES::EffectWakeCost::CYCLES_A_SAMPLE)
  end

  # For each wake of +game+ over +frames+ frames, in order, the cycles from each effect's walk to
  # the next's, the last's to the walk's end, each mark's own taken off: a span each effect, in
  # rank order.
  def walk_wakes(game, frames: 60)
    wake_phases(game, frames: frames).map { |wake| spans(wake, :effect_walking, %i[effect_walking effects_walked]) }
  end

  # +wake+'s looks and the song's claims, from the voices' work begun to every effect looked at, in
  # cycles, every mark's own taken off.
  def looks_column(wake)
    ((wake[:looks_done] - wake[:voices_begun] - ((marks_inside(wake, :voices_begun, :looks_done) + 1) * MARK_SAMPLES)) *
      SNES::EffectWakeCost::CYCLES_A_SAMPLE)
  end

  # A song of every voice, a long effect sounding on the parts of +held+ (nil for a square) from pass 20,
  # and a short one of the parts of +asked+ of lower rank asked every three passes after, over it: its
  # events on a voice the long one holds lose it. By default both are on every voice.
  def held_voices_game(held: EVERY_VOICE, asked: EVERY_VOICE)
    note = ->(plays, key, length) { Score::Part.new(plays: plays, notes: [Score::Note.new(at: 0, key: key, length: length)]) }
    long = Score.new(tempo: 150, parts: held.map { |plays| note.call(plays, :C4, 90) })
    short = Score.new(tempo: 150, parts: asked.map { |plays| note.call(plays, :E4, 2) })
    VBlank.game("WEIGH HELD", consoles: %i[gba snes]) do
      song :tune do
        tempo 900
        EVERY_VOICE.each_with_index { |plays, n| voice(:"p#{n}", plays: plays) { 64.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } } }
      end
      sfx = sound_effects :sfx, { long: long, short: short }
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        sfx.play :long if pass == 20
        sfx.play :short if pass > 22 && pass % 3 == 0
      end
    end
  end

  # +cuts+ effects each of a group of its own (b0 and on) sounding on the first square from pass
  # 10, a higher one (a) taking the voice at 15 and ending, a lower one (c) taking it at 25, and at
  # 30 another of each b's group (r0 and on, ranked below every b and above c) cutting each b off:
  # each b is cut off sounding, holding no voice, above the voice's holder.
  def cut_holding_nothing_game(cuts)
    effects = { a: one(:G5, group: :ga, priority: 3, length: 4) }
    cuts.times { |n| effects[:"b#{n}"] = one(:C5, group: :"gb#{n}", priority: 2, length: 60) }
    cuts.times { |n| effects[:"r#{n}"] = one(:D5, group: :"gb#{n}", priority: 2, length: 60) }
    effects[:c] = one(:E5, group: :gc, priority: 1, length: 60)
    asked_at = { a: 15, c: 25 }
    cuts.times { |n| asked_at.merge!(:"b#{n}" => 10, :"r#{n}" => 30) }
    game_over_two_squares(effects, every: 80, second: false, asked_at: asked_at)
  end

  # Eight effects each of a group of its own, each a note on parts of +kinds+ (nil for a square),
  # asked again while they sound, so each ask cuts its group's pending one off in its word; or, where
  # +apart+, a group of two such effects ranked either side of eight one-note effects of no group,
  # the higher asked while the lower sounds, cutting it off in the other word.
  def several_parts_cut_game(kinds, apart: false)
    parted = ->(key, **settings) { Score.new(tempo: 150, **settings, parts: kinds.map { |kind| Score::Part.new(plays: kind, notes: [Score::Note.new(at: 0, key: key)]) }) }
    return game_over_two_squares((0...8).to_h { |n| [:"g#{n}", parted.call(:E5, group: :"grp#{n}", priority: 1, length: 30)] }, every: 12) unless apart

    effects = { high: parted.call(:E5, group: :pair, priority: 2, length: 6) }
    8.times { |n| effects[:"e#{n}"] = one(:C5, priority: 1) }
    effects[:low] = parted.call(:G5, group: :pair, priority: 0, length: 30)
    game_over_two_squares(effects, every: 12, asked_at: { low: 3, high: 6 }.merge((0...8).to_h { |n| [:"e#{n}", 9] }))
  end

  # player_claim's bytes in a game at the music volume, built alone, looking at a note's envelope
  # as it claims where +alone+. Every label it reaches outside itself is placed before it, at one
  # address, so the two builds differ only where the look is.
  def claim_bytes(alone:)
    outside = []
    loop do
      spc = SNES::SPC700.new(origin: 0x0200)
      outside.each { |name| spc.label(name) }
      SNES::Runtime::SoundProgram.emit_claims(spc, true, alone: alone)
      begin
        return spc.assembled.unpack("C*")
      rescue SNES::SPC700::Error => e
        name = e.message[/\Ano label (\S+)\z/, 1]
        raise unless name

        outside << name
      end
    end
  end

  # How many of +wake+'s marks come after +from+'s and before +to+'s.
  def marks_inside(wake, from, to) = wake[:marks].count { |_, at| at > wake[from] && at < wake[to] }

  # Each span of +wake+ from a mark of +from+ to the next mark of any phase, where that is one of
  # +to+, in cycles, the mark's own taken off.
  def spans(wake, from, to)
    wake[:marks].each_cons(2).filter_map do |(phase, at), (after, later)|
      ((later - at) * SNES::EffectWakeCost::CYCLES_A_SAMPLE) - MARK_CYCLES if phase == from && to.include?(after)
    end
  end

  def assert_key_ons_soon(wakes)
    latest = wakes.map { |keyed| keyed.map(&:first).max.to_i }
    assert_operator latest.max, :<=, KEY_ON_SAMPLES, "samples from each blank's first word to its last key-on: #{latest.inspect}"
  end

  # The dearest wake's span of each kind in +game+, in samples: the voices' steps at the wake's end
  # (:stepped), the walk (:walk), the switch's stops and copy (:switch), and the voices written
  # (:written).
  def swell_spans(game)
    wakes = wake_phases(game, frames: 200)
    span = ->(from, to) { wakes.filter_map { |wake| wake[from] && wake[to] && (wake[to] - wake[from]) }.max }
    { stepped: span.call(:walked, :reading_ahead), walk: span.call(:voices_written, :walked),
      switch: span.call(:switching, :voices_planning), written: span.call(:looks_done, :voices_written) }
  end

  # #test_a_swell_held_under_the_music_volume_costs_at_most_its_terms's game: two songs switched
  # every 45 passes, each of +squares+ square parts (and a drum where +drum+) of long notes at volume
  # 2, swelling fast where +swells+ (the squares only where +square_swells+), wobbling where
  # +vibrato+, and the music volume at 20 and 100 by turns.
  def swelling_game(squares, drum, swells, vibrato: false, square_swells: true)
    wobble = { depth: 15, speed: 1, after: 0 }
    VBlank.game("SWELL COST", consoles: %i[gba snes]) do
      %i[tune other].each do |name|
        song name do
          tempo 150
          squares.times do |n|
            voice(:"part#{n}") do |v|
              v.volume 2
              v.swell :fast if swells && square_swells
              v.vibrato(**wobble) if vibrato
              4.times { v.note(n.zero? ? :C5 : :A3, :whole) }
            end
          end
          next unless drum

          voice(:drum, plays: :noise) do |v|
            v.volume 2
            v.swell :fast if swells
            4.times { v.note :C2, :whole }
          end
        end
      end
      pass = 0
      game_loop do
        pass += 1
        if pass % 90 < 45
          play_song :tune
        else
          play_song :other
        end
        if pass % 2 == 0
          music_volume 20
        else
          music_volume 100
        end
      end
    end
  end

  # A part of sixteenths at volume 6 with no music volume, a square or (+plays+) the drum, every
  # note swelling where +swells+, and heard from the right alone where +pans+.
  def rising_game(plays, swells, pans: false)
    VBlank.game("SWELL RISE", consoles: %i[gba snes]) do
      song :tune do
        tempo 900
        voice(:part, plays: plays) do |v|
          v.volume 6
          v.pan :right if pans
          16.times { |i| v.note(i.even? ? :C5 : :E5, :sixteenth, **(swells ? { swell: :fast } : {})) }
        end
      end
      play_song :tune
      game_loop {}
    end
  end

  # A lead of sixteenths at a music volume, its last note sliding up where +slides+.
  def last_note_sliding(slides)
    VBlank.game("SLIDE START", consoles: %i[gba snes]) do
      song :tune do
        tempo 900
        voice(:lead) { |v| 16.times { |i| v.note(i.even? ? :C5 : :E5, :sixteenth, **(slides && i == 15 ? { slide_up: :slow } : {})) } }
      end
      music_volume 80
      play_song :tune
      game_loop {}
    end
  end
  # A song of +lanes+ lanes of an organ shaped by +envelope+ (the first lane's shaped by the chip where +chip+
  # gives its bytes), each a held note a frame at a volume of its own and panned to +pan+, played every pass;
  # where +level+ the music volume moves every pass. With +beside+, a part on each voice of the console's,
  # which leaves recordings four; +silent+ adds a song never played whose note is heard as a rest; +effects+ (a
  # Score each, by name) are never asked; +held+ makes each lane one long note, so no lane's place is taken again.
  def relevel_lanes_game(lanes, level:, envelope: nil, chip: nil, pan: nil, beside: false, silent: false, effects: {}, held: false)
    VBlank.game("RELEVEL LANES", consoles: %i[gba snes]) do
      sound_effects :sfx, effects unless effects.empty?
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      instrument :chip, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: chip if chip
      song :walk do
        tempo 900
        EVERY_VOICE.each_with_index { |kind, at| voice(:"v#{at}", **(kind ? { plays: kind } : {})) { note :C4, :whole } } if beside
        lanes.times do |lane|
          voice(:"lane#{lane}", plays: lane.zero? && chip ? :chip : :organ) do
            pan(pan) if pan
            if held # one note, so each pass the music volume moves its place holds it
              note :C4, :whole, volume: 15 - lane
            else
              8.times { |i| note(i.even? ? :C4 : :D4, :sixteenth, volume: 15 - lane - (i % 3)) }
            end
          end
        end
      end
      song(:quiet) { voice(:hushed, plays: :organ) { note :D4, :sixteenth, volume: 0 } } if silent
      n = 0
      game_loop do
        n += 1
        play_song :walk
        if level
          music_volume 50 if n.even?
          music_volume 100 if n.odd?
        end
      end
    end
  end

  # Two songs of +lanes+ lanes of an organ shaped by +envelope+ and panned to +pan+, switched every twenty
  # passes, at a music volume of 70 where +level+.
  def level_switching_game(lanes, level:, envelope: nil, pan: nil)
    VBlank.game("LEVEL SWITCHING", consoles: %i[gba snes]) do
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      song :a do
        tempo 900
        lanes.times { |lane| voice(:"a#{lane}", plays: :organ) { pan(pan) if pan; note :C4, :sixteenth, volume: 12 } }
      end
      song :b do
        tempo 450
        lanes.times { |lane| voice(:"b#{lane}", plays: :organ) { pan(pan) if pan; note :E4, :whole, volume: 9 } }
      end
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 40
        if n < 20
          play_song :a
        else
          play_song :b
        end
        music_volume 70 if level
      end
    end
  end

  # A song of a lane resting every other quarter and +effects+ (a Score each, by name), each asked on the
  # 35th pass of every 60, at a music volume of 60 where +level+, the organ shaped by +envelope+.
  def level_effect_lanes_game(effects, level:, envelope: nil)
    VBlank.game("LEVEL EFFECT LANES", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, effects
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      song :tune do
        tempo 900
        voice(:r, plays: :organ) do
          note :C4, :quarter
          rest :quarter
        end
      end
      tick = 0
      game_loop do
        tick += 1
        play_song :tune
        music_volume 60 if level
        effects.each_key { |name| sfx.play(name) if tick % 60 == 35 }
      end
    end
  end
  # Two songs of seven recorded parts, each an organ shaped by a falling envelope (the first by the chip's
  # own bytes), panned apart, a note every other frame on a row past CompactSongs::ROW_LIMIT, at a music
  # volume moved every pass, switched every thirty passes.
  def seven_part_songs_game(effects: {}, asked: 0)
    VBlank.game("SEVEN PARTS", consoles: %i[gba snes]) do
      sfx = sound_effects :sfx, effects unless effects.empty?
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: FALLING
      instrument :chip, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: CHIP
      song :fill do
        tempo 900
        voice(:run, plays: :organ) { 230.times { |i| note 300 + i, :sixteenth } }
      end
      %i[a b].each_with_index do |name, at|
        song name do
          tempo 900
          7.times do |lane|
            voice(:"l#{lane}", plays: lane.zero? ? :chip : :organ) do
              pan((lane - 3) / 4.0)
              note 700 + at + lane, :eighth, volume: 15 - lane
              note 800 + at + lane, :eighth, volume: 9 + lane
            end
          end
        end
      end
      n = 0
      game_loop do
        n += 1
        n = 0 if n == 60
        if n < 30
          play_song :a
        else
          play_song :b
        end
        music_volume(n.even? ? 50 : 100)
        effects.each_key { |name| sfx.play(name) if n % 20 == 7 } if asked.positive?
      end
    end
  end
end
