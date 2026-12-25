# frozen_string_literal: true

require "test_helper"
require "stringio"

# A game that fills the first 8K of work RAM. The runtime keeps its state there, the sound effects'
# most of all, and the game's variables after it. When they do not all fit, the runtime's tables
# (the sound's queue and log, the cells waiting for the blank) go further on first, then the
# variables the game names least. The game plays as the interpreter plays it on a plain cartridge
# and on a Super FX one, and only a game whose sound effects fill the first 8K on their own is
# refused.
class TestSNESCrowdedWorkRAM < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  KEYS = %i[C5 D5 E5 F5 G5 A5 B5].freeze
  HOT = 100

  # +effects+ sound effects, one asked for on each pass in turn, and +variables+ numbers, a few
  # of them busy every pass and +approaches+ of them stepping towards another; a bar as long as a
  # sum of them shows what the game worked out. With +all_stepped+ every one of the numbers is stepped
  # once a pass, and in a loop of 16 turns HOT numbers are each read twice, more than the direct
  # page holds, and a number `looped` once. With +console_player+ each effect is heard from the left,
  # which keeps the game on the console's own player (Lowering::Sound.sound_program?), whose effects
  # keep their state in work RAM; the sound unit's program keeps theirs in its own memory.
  def self.crowded(effects:, variables:, approaches: 0, variants: {}, all_stepped: false, console_player: false)
    scores = Array.new(effects) do |i|
      Score.new(tempo: 150, priority: 10, parts: [Part.new(notes: [Note.new(at: 0, key: KEYS[i % KEYS.size], length: 2 + (i % 3))],
                                                           pan: (:left if console_player))])
    end
    VBlank.game("CROWDED", consoles: %i[gba snes], variants: variants) do
      enable_sound
      sfx = sound_effects :sfx, scores.each_with_index.to_h { |score, i| [:"effect#{i}", score] }
      # `var` in this game: the test crowds work RAM with numbers of their own, some by made-up
      # names (an Array would be one list), and a plain number nothing writes is settled when the
      # game is built.
      many = Array.new(variables) { |i| var :"number#{i}", i }
      busy = 0
      pass = 0
      which = 0
      total = 0
      looped = var :looped, 1
      hot = all_stepped ? Array.new(HOT) { |i| var :"hot#{i}", i } : []
      game_loop do
        if all_stepped
          many.each_index { |at| many[at] += 1 }
          repeat(16) do
            hot.each { |number| total += number + number }
            total += looped
          end
        end
        pass += 1
        4.times { busy += 1 }
        which = pass % effects
        sfx.play which
        many[0] += 1
        many[variables - 1] += many[0] + busy
        total = many[variables - 1] - many[variables / 2]
        # Each `approach!` keeps a number of its own the game never named. A few a pass, in turn.
        many.first(approaches).each_slice(10).with_index do |slice, turn|
          slice.each_index { |at| many[(turn * 10) + at] += many[(turn * 10) + at].approach(busy, 3) - many[(turn * 10) + at] } if pass % (approaches / 10) == turn
        end
        fill_rect 0, 0, 64, 8, :black
        draw_rect_at 0, 0, (total & 63) + 1, 8, :green
      end
    end
  end

  # Methods, not constants: the game's block holds game code (`pass += 1`), and a block kept in a
  # constant is made shareable, which cannot run game code as normal Ruby.
  private def crowded_game = self.class.crowded(effects: 40, variables: 1300, approaches: 200)
  # More numbers than the first 64K holds. The sound program keeps its effects' state in the sound
  # unit's memory, so the runtime leaves room for about 1,250 numbers there and 1,300 no longer
  # crowd it.
  private def crowded_past_the_first_64k = self.class.crowded(effects: 40, variables: 2000, approaches: 200)
  private def crowded_on_chip = self.class.crowded(effects: 40, variables: 1300, approaches: 200, variants: { snes: :superfx })

  private def built(game) = SNES.new.build(game.program(console: :snes)).built

  def test_a_crowded_game_plays_as_the_interpreter_plays_it
    game_player.run(crowded_game.program(console: :snes), frames: 12)
  end

  def test_a_crowded_game_plays_as_the_interpreter_plays_it_on_a_super_fx_cartridge
    game_player.run(crowded_on_chip.program(console: :snes, variant: :superfx), frames: 12)
  end

  # The runtime's tables go first, and the variables the game names most stay near.
  def test_the_tables_go_further_on_before_the_busy_variables
    places = built(crowded_past_the_first_64k)

    assert_operator places.runtime.fetch(SNES::Runtime::Sound::LOG), :>, 0xFFFF
    assert_operator places.variables.fetch(:busy), :<, 0x10000
    assert_operator places.variables.fetch(:number1500), :>, 0xFFFF
  end

  # The variables that stay near are ranked by the loops around them (Backends::VariableUse), as the
  # direct page's are: a number read once in a loop stays near before numbers stepped once a pass,
  # though a count of the places each is named puts it below them. The loop's busier numbers take
  # the direct page, so `looped` is ranked for the rest of the first 8K.
  def test_a_number_read_in_a_loop_stays_near_before_numbers_stepped_once_a_pass
    places = built(self.class.crowded(effects: 40, variables: 1300, all_stepped: true))

    looped = places.variables.fetch(:looped)

    refute SNES::Memory.direct?(looped), "the loop's busier numbers take the direct page"
    assert_operator looped, :<, 0x10000
    assert(places.variables.values.any? { |at| at > 0xFFFF }, "some numbers go further on")
  end

  # A game with room keeps everything where it always was.
  def test_a_game_with_room_keeps_its_tables_near
    places = built(self.class.crowded(effects: 4, variables: 40))

    assert_operator places.runtime.fetch(SNES::Runtime::Sound::LOG), :<, 0x10000
    assert_operator places.variables.fetch(:number39), :<, 0x10000
  end

  def test_sound_effects_that_fill_the_first_8k_are_refused_in_plain_words
    error = assert_raises(SNES::LoweringError) { built(self.class.crowded(effects: 110, variables: 4, console_player: true)) }

    assert_match(/fewer sound effects/, error.message)
  end

  # Effects played from the sound unit's program keep their state in its memory: as many as a game on
  # it has, here 32, put on the program over the bound (EffectWakeCost), which keeps 32 asked at
  # once off it.
  def test_sound_effects_on_the_sound_program_leave_the_first_8k
    places = SNES::EffectWakeCost.passing_over { built(self.class.crowded(effects: 32, variables: 4)) }

    assert places.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS)
    assert_operator places.runtime.fetch(SNES::Runtime::Sound::LOG), :<, 0x10000
  end
end
