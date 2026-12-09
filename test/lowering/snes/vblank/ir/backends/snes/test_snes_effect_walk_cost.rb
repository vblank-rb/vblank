# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the walk of a wake costs the Super Nintendo's sound program (SNES::Runtime::SoundProgram) when
# sound effects with recorded parts are asked together, held to the sum the build checks a game against
# (SNES::EffectWakeCost, the walk's share of its wake): never below what bsnes spends, and no more than
# it costs.
#
# An effect of no group is, at any wake, in one state: asked and starting, at a later step, counting its
# frames down, or at its end. So the sum takes the dearest of those for each effect and not their total.
class TestSNESEffectWalkCost < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  PORT_ZERO = 0x2140
  KEY_ON = 0x4C
  FRAME_SAMPLES = 533 # 32,000 samples a second over about 60 frames
  SETTLED_FRAMES = 30 # Frames from power-on past the sound unit being sent its program
  PHASE_MARK = SNES::Runtime::SoundProgram::PHASE_MARK
  MARK_CYCLES = 10    # A phase mark's own two instructions, in the sound unit's cycles
  ASKED_AT = 35       # The pass every effect is asked in

  # +count+ effects of no group, each a recorded part of +notes+ notes, all asked in one pass. The notes are twelve frames
  # apart, so an effect's dearest state is its start, the state this asks every one of them in; a note a frame after
  # the one before makes a later step dearer (the step after it is due at once), which no pass of asks reaches.
  private def asked_together_game(count, notes)
    effects = count.times.to_h do |number|
      played = Array.new(notes) { |note| Score::Note.new(at: note * 12, key: :C4, length: 3) }
      [:"e#{number}", Score.new(tempo: 150, parts: [Score::Part.new(plays: :organ, notes: played)])]
    end
    VBlank.game("ASKED TOGETHER", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == ASKED_AT
      end
    end
  end

  # Each wake of +game+ over its first frames, built with the phase marks and played whatever the bound says,
  # as [phase, sound-unit cycles after its blank's first word] pairs, in order.
  private def marked_wakes(game, frames: 100)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      SNES::EffectWakeCost.passing_over { game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten
      blanks = writes.select { |write| write.chip == :port && write.address == PORT_ZERO }
                     .chunk_while { |before, after| after.sample - before.sample < FRAME_SAMPLES / 2 }.map { |words| words.first.sample }
      writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK && write.sample >= blanks.first && write.sample < blanks.last }
            .group_by { |write| blanks.select { |blank| blank <= write.sample }.max }
            .map { |blank, marks| marks.map { |mark| [phases.fetch(mark.value), (mark.sample - blank) * SNES::EffectWakeCost::CYCLES_A_SAMPLE] } }
    end
  end

  # The cycles of +wake+ (its marks) from the first mark of +from+ to the last mark of +to+, the marks' own taken off.
  private def span(wake, from, to)
    first = wake.index { |phase, _| phase == from }
    last = wake.rindex { |phase, _| phase == to }
    return 0 unless first && last && first < last

    wake[last].last - wake[first].last - (MARK_CYCLES * (last - first))
  end

  # What the walk's sum stands for in the wake that asks every effect: the asks decided (the sum counts a word's deciding with
  # its starts, "The asks and the walk together" in EffectWakeCost), the notes' places set and their entries kept after the
  # key-ons, then the effects walked and the song's frame.
  private def walk_cycles(game)
    marked_wakes(game).filter_map do |wake|
      next unless wake.any? { |phase, _| phase == :effect_walking }

      span(wake, :word_deciding, :decided) + span(wake, :lanes_keyed, :lanes_finished) + span(wake, :effect_walking, :walked)
    end.max
  end

  private def walk_sum(game) = SNES::EffectWakeCost.from_program(game.program(console: :snes)).wake_parts[2]

  # The walk's sum for recorded effects asked together is what bsnes spends, from above and to a tenth: an effect's
  # start and its end are not both counted for it (the sum was over twice what bsnes spends), nor is a rest on a
  # recorded part given a voice back. Eight effects are as many as there are places for.
  def test_the_walk_sum_of_recorded_effects_asked_together_is_what_it_costs
    [1, 3, 8].each do |count|
      game = asked_together_game(count, 2)
      measured = walk_cycles(game)
      sum = walk_sum(game)

      assert_operator measured, :<=, sum, "#{count} effects, the walk in bsnes, in cycles, against its sum"
      assert_operator measured, :>, sum * 9 / 10, "#{count} effects, the walk's sum is no more than it costs"
    end
  end

  # Ten effects ask for more notes than the eight places hold, and the sum counts a lane listed for each, as it must where
  # some of them are resting lanes giving their places back. So it is never below what bsnes spends.
  def test_the_walk_sum_of_ten_recorded_effects_is_never_below_what_it_costs
    game = asked_together_game(10, 2)

    assert_operator walk_cycles(game), :<=, walk_sum(game), "the walk in bsnes, in cycles, against its sum"
  end
end
