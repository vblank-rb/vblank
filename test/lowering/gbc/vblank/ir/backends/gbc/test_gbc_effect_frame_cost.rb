# frozen_string_literal: true

require "test_helper"

# What a frame of each sound effect still sounding costs the Color, in the processor's cycles, with
# many effects (played from rows in the banks, Runtime::EffectTable) and with few (a routine of
# each effect's own, Runtime::Effects).
class TestGBCEffectFrameCost < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)
  SOUNDING = 6
  FRAMES_MEASURED = 180
  SOUND_ROUTINES = /\Art_(timer|music|sfx|claim|note_sounds|voice)/

# The budget comes from the console's own driver. Counted off pret's pokered, audio/engine_1.asm,
# a channel with its note delay not yet spent costs, in Game Boy cycles (T-cycles, four to a
# machine cycle, which is the unit the profiler counts):
#
# - Audio1_UpdateMusic's loop for the channel, up to the call and back to the next: 124
#   (ld b,0 / ld hl / add hl,bc / ld a,[hl] / and a / jr z / ld a,c / cp / jr nc / call, then
#   ld a,c / inc c / cp / jr nz).
# - Audio1_ApplyMusicAffects, an effect channel with no note due, to its first return, no pitch
#   slide and no vibrato: 244 (the delay counter read, tested against 1, taken down and stored:
#   92; the flags read for the duty cycle: 44; the flags read for "execute music" and "noise or
#   sfx", skipping the slide and vibrato to the ret: 108).
#
# That is 368. It is 38 instructions, none of them a bank switch.
#
# The Color's effect is passed over on one read of the frame it is next due at
# (Runtime::EffectTable::NEXT_QUIET) and switches no bank, but the cost is above pokered's
# channel: its walk goes over each awake effect twice (once above the song, once below it, where
# pokered's loop goes over each channel once), and then sweeps. So the budget is pokered's count
# times 1.5, the second visit and the sweep being each a part of a loop's step. A measured
# cost above this fails, and is a gap to bring down, not a budget to raise.
  POKERED_IDLE_CHANNEL_CYCLES = 368
  WALK_ALLOWANCE = 1.5
  MOST_CYCLES_A_SOUNDING_EFFECT = (POKERED_IDLE_CHANNEL_CYCLES * WALK_ALLOWANCE).round

  # An effect of one note and then a long rest: it sounds for the whole measurement, and every
  # wake after its first is a frame with nothing for it to play.
  private def long_blip = Score.new(tempo: 125, ticks_per_beat: 24, length: 1500, plays_once: true,
                                    parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  private def game(count, asked:)
    effects = Array.new(count) { |n| [:"e#{n}", long_blip] }.to_h
    names = effects.keys.first(asked)
    rate = WAKES
    proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 8
      fx = sound_effects :sfx, effects
      pass = var(:pass, 0)
      game_loop do
        names.each { |name| fx.play name if pass == 4 }
        pass = pass + 1
        wait_vblank
      end
    end
  end

  # The cycles a wake spends in the sound program's routines, once every request has been heard.
  private def cycles_a_wake(game)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program_of(&game))
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      30.times { core.run_frame }
      spent = core.profile_gb(FRAMES_MEASURED)[:spent]
      fixed = cartridge.built.code.select { |_label, place| place.address < 0x4000 }
      starts = fixed.map { |label, place| [label, place.address] }.sort_by(&:last)
      cycles = spent.sum do |key, took|
        address = key & 0xFFFF
        next 0 unless address < 0x4000

        at = starts.bsearch_index { |_label, start| start > address } || starts.length
        at.positive? && starts[at - 1].first.to_s.match?(SOUND_ROUTINES) ? took : 0
      end
      console = VBlank::Console::COLOR
      cycles / (FRAMES_MEASURED * console.cycles_a_frame * WAKES / console.cycles_a_second).to_f
    ensure
      core&.destroy
    end
  end

  private def cycles_a_sounding_effect(count)
    (cycles_a_wake(game(count, asked: SOUNDING)) - cycles_a_wake(game(count, asked: 0))) / SOUNDING
  end

  # Effects of two parts with notes far apart and near, so some frames are passed over and some are
  # not, played from their rows and checked against the interpreter on every pass.
  def test_effects_passed_over_between_notes_play_each_note_on_its_frame
    effects = Array.new(40) do |n|
      first = Score::Part.new(notes: [0, 5 + (n % 4), 20].map { |at| Score::Note.new(at: at, key: :A5, length: 1) })
      second = Score::Part.new(notes: [2, 11].map { |at| Score::Note.new(at: at, key: :C5, length: 1) })
      [:"e#{n}", Score.new(tempo: 125, ticks_per_beat: 24, length: 26, plays_once: true, parts: [first, second])]
    end.to_h
    rate = WAKES
    game = proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 8
      fx = sound_effects :sfx, effects
      pass = var(:pass, 0)
      game_loop do
        fx.play :e3 if pass == 4
        fx.play :e17 if pass == 6
        fx.play :e3 if pass == 40
        pass = pass + 1
        wait_vblank
      end
    end
    run = VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&game), frames: 90)

    assert_equal %i[sfx.e3 sfx.e17 sfx.e3], run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }
  end

  private def played_names(effects, frames:, &asks)
    rate = WAKES
    game = proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 8
      fx = sound_effects :sfx, effects
      pass = var(:pass, 0)
      game_loop do
        asks.call(self, fx, pass)
        pass = pass + 1
        wait_vblank
      end
    end
    run = VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&game), frames: frames)
    run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }
  end

  # A square part names no instrument.
  private def plays_named(plays) = plays == :square ? {} : { plays: plays }

  private def many_short_effects(extra)
    Array.new(40) { |n| [:"e#{n}", Score.new(tempo: 125, ticks_per_beat: 24, length: 6, plays_once: true, parts: [
      Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])] }.to_h.merge(extra)
  end

  # An effect asked for again while it still sounds starts over from its first note, so a frame
  # passed over for it must not be one it starts on.
  def test_an_effect_asked_again_while_it_sounds_starts_over
    long = Score.new(tempo: 125, ticks_per_beat: 24, length: 40, plays_once: true,
                     parts: [Score::Part.new(notes: [0, 20, 35].map { |at| Score::Note.new(at: at, key: :A5, length: 1) })])
    names = played_names(many_short_effects(long: long), frames: 90) do |_game, fx, pass|
      fx.play :long if pass == 4 || pass == 12
    end

    assert_equal %i[sfx.long sfx.long], names
  end

  # One of a group asked for while another of it sounds cuts the other off, which a frame passed
  # over for the one sounding must not hide.
  def test_an_effect_cut_off_by_its_group_while_it_sounds_stops
    mild = Score.new(tempo: 125, ticks_per_beat: 24, length: 40, plays_once: true, group: :voice, priority: 0,
                     parts: [Score::Part.new(notes: [0, 30].map { |at| Score::Note.new(at: at, key: :A5, length: 1) })])
    strong = Score.new(tempo: 125, ticks_per_beat: 24, length: 8, plays_once: true, group: :voice, priority: 1,
                       parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 1)])])
    names = played_names(many_short_effects(mild: mild, strong: strong), frames: 90) do |_game, fx, pass|
      fx.play :mild if pass == 4
      fx.play :strong if pass == 10
    end

    assert_equal %i[sfx.mild sfx.strong], names
  end

  # The most parts an effect has on the Color is four (two square, one wave, one noise), which is
  # all the room an effect's state has for its due frame (EffectTable::MOST_PARTS_WITH_NEXT_QUIET),
  # so that one effect never turns the pass-over off for the whole table. A fifth part is refused
  # when the game is built.
  def test_an_effect_of_four_parts_among_short_ones_matches_the_interpreter
    part = ->(plays, at) { Score::Part.new(**plays_named(plays), notes: at.map { |t| Score::Note.new(at: t, key: :A5, length: 1) }) }
    four = Score.new(tempo: 125, ticks_per_beat: 24, length: 30, plays_once: true,
                     parts: [part.(:square, [0, 9]), part.(:square, [3, 12]), part.(:wave, [6, 15]), part.(:noise, [1, 18])])
    names = played_names(many_short_effects(four: four), frames: 90) do |_game, fx, pass|
      fx.play :four if pass == 4
      fx.play :e7 if pass == 8
    end

    assert_equal %i[sfx.four sfx.e7], names
  end

  def test_an_effect_of_five_parts_is_refused
    part = ->(plays) { Score::Part.new(**plays_named(plays), notes: [Score::Note.new(at: 0, key: :A5, length: 1)]) }
    five = Score.new(tempo: 125, ticks_per_beat: 24, length: 10, plays_once: true,
                     parts: %i[square square square wave noise].map(&part))
    error = assert_raises(VBlank::IR::Backends::GBC::LoweringError) do
      played_names(many_short_effects(five: five), frames: 10) { |_game, fx, pass| fx.play :five if pass == 2 }
    end

    assert_match(/more than two parts on the square voices/, error.message)
  end

  def test_an_effect_sounding_with_no_note_this_frame_costs_a_wake_little_with_many_effects
    cost = cycles_a_sounding_effect(40)

    assert_operator cost, :<=, MOST_CYCLES_A_SOUNDING_EFFECT, "an effect sounding costs #{cost.round} cycles a wake"
  end

  def test_an_effect_sounding_with_no_note_this_frame_costs_a_wake_little_with_few_effects
    cost = cycles_a_sounding_effect(8)

    assert_operator cost, :<=, MOST_CYCLES_A_SOUNDING_EFFECT, "an effect sounding costs #{cost.round} cycles a wake"
  end
end
