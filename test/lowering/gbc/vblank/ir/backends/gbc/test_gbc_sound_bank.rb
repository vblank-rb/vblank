# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# A Color game with a request list keeps the list, and what each of its effects played from tables
# keeps while it sounds, in a bank of work memory of their own (GBC::Runtime::SoundBank), so they
# take nothing from the 4K that is always in view.
class TestGBCSoundBank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Score = VBlank::Audio::Score
  CONSOLE = VBlank::Console.described(:gbc)
  BLANK_RATE = Rational(CONSOLE.cycles_a_second, CONSOLE.cycles_a_frame)

  # Too many effects for each to have routines of its own.
  EFFECTS = 55
  ASKED = [0, 4, 9, 14, 3, 8, 13, 18, 23, 28, 31, 54].freeze

  private def effect(n)
    Score.new(tempo: 125, ticks_per_beat: 24, length: 6 + (n % 7), plays_once: true, priority: n % 5,
              parts: [Score::Part.new(notes: (0...3).map { |k| Score::Note.new(at: k * 2, key: :A5, length: 1) })])
  end

  # Asks for many effects in one pass, then asks in the middle of passes that run over several
  # frames, so wakes come between one ask and the next. A list of numbers fills the half of work
  # memory that the sound bank shares its addresses with, and is added up on every pass, so a byte
  # written or read in the wrong bank shows in the numbers.
  private def game(rate, this_frame: false)
    effects = Array.new(EFFECTS) { |n| [:"e#{n}", effect(n)] }.to_h
    asked = ASKED
    proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 12
      fx = sound_effects :sfx, effects
      filler = list :filler, capacity: 1500, width: :half
      count = var(:count, 0)
      sum = var(:sum, 0)
      busy = var(:busy, 0)
      repeat(1500) { |i| filler.push(i * 3) }
      game_loop do
        asked.each { |n| fx.play n } if count == 10
        if count == 16 || count == 17 || count == 18
          fx.play 2
          repeat(1500) { busy += 1 }
          fx.play 7
          repeat(1500) { busy += 1 }
          fx.play 12, this_frame: this_frame
          fx.play 17
        end
        asked.each { |n| fx.play n } if count == 30
        stop_music if count == 34
        sum = 0
        repeat(1500) { |i| sum += filler[i] }
        count += 1
      end
    end
  end

  # A painted screen keeps its own places in work memory and works with other banks in view, so
  # the sound program must not push them into the banked half however many effects there are.
  PAINTED_EFFECTS = 58

  private def painted_game
    effects = Array.new(PAINTED_EFFECTS) { |n| [:"e#{n}", effect(n)] }.to_h
    tune = Score.new(tempo: 125, ticks_per_beat: 24, length: 96,
                     parts: [Score::Part.new(notes: (0...24).map { |k| Score::Note.new(at: k * 4, key: :C5, length: 3) })])
    proc do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), effects_at_once: 12
      fx = sound_effects :sfx, effects
      music = songs :music, [tune]
      count = var(:count, 0)
      x = var(:x, 8)
      game_loop do
        music.play 0 if count == 1
        fx.play 4 if count % 10 == 5
        fill_rect x, 40, 6, 6, :red
        pixel x, 100, :white
        x += 1
        count += 1
      end
    end
  end

  def test_a_painted_game_with_many_effects_draws_as_the_interpreter_does
    GBC::CheckedRun.new.run(program_of(painted_game), frames: 60) # raises where they part
  end

  # What grows with the number of effects, and the request list, are all in the sound bank, so
  # forty more effects add nothing to work memory.
  GROWING_PLACES = ["rt sfx states", "rt sfx awake", "rt sfx held back", "rt timer requests"].freeze

  private def built_with(effects)
    set = Array.new(effects) { |n| [:"e#{n}", effect(n)] }.to_h
    built(proc do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), effects_at_once: 12
      fx = sound_effects :sfx, set
      game_loop { fx.play 2 }
    end)
  end

  def test_forty_more_effects_add_nothing_to_work_memory
    some = built_with(EFFECTS)
    more = built_with(EFFECTS + 40)

    GROWING_PLACES.each do |name|
      assert_equal :sound, more.work_claims.find { |claim| claim.name == name }&.memory, name
    end
    assert_equal some.work_used, more.work_used
  end

  # The processor's cycles (at double speed) that sending one ask to the request list may cost:
  # the measured cost of the routine that sends it, with the switch of bank, and a few
  # instructions to spare.
  MOST_CYCLES_AN_ASK = 376
  SEND_ROUTINES = %w[rt_timer_send_listed rt_timer_send_in_view].freeze
  ASKS_A_PASS = 4
  FRAMES_MEASURED = 120

  def test_an_ask_costs_no_more_than_its_budget
    effects = Array.new(EFFECTS) { |n| [:"e#{n}", effect(n)] }.to_h
    game = proc do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), effects_at_once: 12
      fx = sound_effects :sfx, effects
      game_loop { [0, 4, 9, 14].each { |n| fx.play n } }
    end
    rom = VBlank.build("ASKCOST", console: :gbc, out: StringIO.new, err: StringIO.new, &game)
    cycles, passes = send_cycles(rom)

    assert_operator passes, :>=, FRAMES_MEASURED - 2
    assert_operator cycles.fdiv(passes * ASKS_A_PASS), :<=, MOST_CYCLES_AN_ASK
  end

  private def send_cycles(rom)
    VBlank::Diagnostics::Emulator.load!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, rom.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      60.times { core.run_frame }
      passes_at = rom.built.runtime.fetch(GBC::Runtime::Frame::PASSES)
      before = core.bus_read32(passes_at)
      spent = core.profile_gb(FRAMES_MEASURED)[:spent]
      starts = rom.built.code.filter_map { |label, at| [at.address, label.to_s] if at.address < 0x4000 }.sort
      cycles = spent.sum do |key, took|
        address = key & 0xFFFF
        at = address < 0x4000 && starts.bsearch_index { |start, _label| start > address }
        at && at.positive? && SEND_ROUTINES.include?(starts[at - 1].last) ? took : 0
      end
      [cycles, core.bus_read32(passes_at) - before]
    ensure
      core&.destroy
    end
  end

  # A place is kept in the half always in view only where something reads it with another bank in
  # view, so these games, which a Color has the memory for, build.

  BIG_MAP = Array.new(64) { |row| (0...64).map { |col| ((row * 7) + (col * 3)) % 5 < 2 ? "o" : "#" }.join }.freeze

  # A game on a map bigger than the console's grid: +effects+ sound effects on the driver's timer,
  # +song+, a list of +list+ halves, +variables+ numbers of its own, and the map's rows bent.
  private def scrolling_game(effects: 0, song: false, list: 0, variables: 0, bent: false, big: true)
    set = Array.new(effects) { |n| [:"e#{n}", effect(n)] }.to_h
    tune = Score.new(tempo: 125, ticks_per_beat: 24, length: 96,
                     parts: [Score::Part.new(notes: (0...24).map { |k| Score::Note.new(at: k * 4, key: :C5, length: 3) })])
    map = big ? BIG_MAP : Array.new(32) { "#" * 32 }
    proc do
      screen :tiled
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:other, "." => :white, "#" => :blue) { (["#.#.#.#."] * 8).join("\n") }
      tiles :set, "#" => :stripe, "o" => :other
      water = background :water, tiles: :set, map: map
      if effects.positive?
        enable_sound
        sound_driver interrupts_per_second: Rational(8000, 96), effects_at_once: 12
        fx = sound_effects :sfx, set
        music = songs :music, [tune] if song
      end
      history = list(:history, capacity: list, width: :half) if list.positive?
      count = var(:count, 0)
      sum = var(:sum, 0)
      numbers = Array.new(variables) { |n| var(:"v#{n}", n) }
      water.scroll_each_row { |row| (row + count) & 7 } if bent
      repeat(list) { |i| history.push(i & 127) } if list.positive?
      game_loop do
        music.play 0 if song && count == 1
        fx.play 3 % effects if effects.positive? && count % 5 == 4
        water.scroll_to(count, 0) unless bent
        numbers.each { |number| sum += number }
        sum += history[(count * 7) % list] if list.positive?
        count += 1
      end
    end
  end

  def test_a_big_map_with_a_sound_effect_builds
    built(scrolling_game(effects: 1))
  end

  def test_a_big_map_with_a_song_builds
    built(scrolling_game(effects: 1, song: true))
  end

  def test_a_bent_screen_with_a_long_list_builds_and_plays_as_the_interpreter_does
    game = scrolling_game(effects: 20, list: 2000, bent: true, big: false)
    built(game)
    GBC::CheckedRun.new.run(program_of(game), frames: 40) # raises where they part
  end

  def test_a_bent_screen_with_many_variables_builds_and_plays_as_the_interpreter_does
    game = scrolling_game(effects: 1, variables: 550, bent: true, big: false)
    built(game)
    GBC::CheckedRun.new.run(program_of(game), frames: 40)
  end

  def test_a_menu_that_changes_cells_beside_a_scene_on_a_big_map_builds
    built(proc do
      screen :tiled
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:other, "." => :white, "#" => :blue) { (["#.#.#.#."] * 8).join("\n") }
      tiles :set, "#" => :stripe, "o" => :other
      count = var(:count, 0)
      state = var(:state, 0)
      scene :menu do
        menu = background :menu, tiles: :set, map: Array.new(32) { "#" * 32 }
        menu.set_tile count % 20, 3, "o"
      end
      scene :play do
        field = background :field, tiles: :set, map: BIG_MAP
        field.scroll_to(count, 0)
      end
      game_loop do
        count += 1
        state = 1 if count > 10
        case state
        when 0 then call :menu
        when 1 then call :play
        end
      end
    end)
  end

  # More than fit this game in the part of the cartridge always in view with the whole start-up
  # there too.
  PAINTED_AND_TILED_EFFECTS = 20

  # A painted screen and a tiled one with sprites, and the sound driver: the painter's lists and
  # the runtime's other places leave no room for the table of the sprites placed, which only the
  # game's own side reads, so it goes in bank 1.

  private def painted_and_tiled_game
    set = Array.new(PAINTED_AND_TILED_EFFECTS) { |n| [:"e#{n}", effect(n)] }.to_h
    proc do
      image(:stripe, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:ship, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :stripe
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), effects_at_once: 12
      fx = sound_effects :sfx, set
      count = var(:count, 0)
      state = var(:state, 0)
      scene :menu do
        screen :bitmap
        pixel count % 100, 40, :red
      end
      scene :play do
        screen :tiled
        water = background :water, tiles: :set, map: Array.new(32) { "#" * 32 }
        water.set_tile count % 20, 3, "#"
        4.times { |k| sprite(:ship, at: [(k * 20) + 8, 20]) }
      end
      game_loop do
        fx.play 3 if count % 5 == 4
        count += 1
        state = 1 if count > 20
        case state
        when 0 then call :menu
        when 1 then call :play
        end
      end
    end
  end

  def test_a_painted_and_tiled_game_with_a_driver_builds_and_plays_as_the_interpreter_does
    rom = VBlank.build("PAINTTILE", console: :gbc, out: StringIO.new, err: StringIO.new, &painted_and_tiled_game)
    assert_operator rom.built.runtime.fetch(GBC::Runtime::Picture::DRAWN), :>=, GBC::Memory::HIGH_START
    v = VBlank::Diagnostics::Verifier.new(rom, frames: 90)
    assert_equal 4, v.sprites.size
    v.close
    run = GBC::CheckedRun.new
    run.run(program_of(painted_and_tiled_game), frames: 60) # raises where they part
    assert_equal 4, run.sprites.size
  end

  # More effects than the sound bank holds everything for: what is left over is kept in view.
  MANY_EFFECTS = 200

  private def effects_game(effects)
    set = Array.new(effects) { |n| [:"e#{n}", effect(n)] }.to_h
    proc do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), effects_at_once: 12
      fx = sound_effects :sfx, set
      count = var(:count, 0)
      game_loop do
        [0, 4, 9, 14, 3, 8, 13, 18, 23].each { |n| fx.play n } if count == 4
        fx.play 2 if count % 9 == 8
        fx.play effects - 1 if count % 7 == 6
        count += 1
      end
    end
  end

  def test_two_hundred_effects_play_as_the_interpreter_does
    built(effects_game(MANY_EFFECTS))
    assert_plays_as_the_interpreter(effects_game(MANY_EFFECTS))
  end

  def test_two_hundred_and_forty_effects_build
    built(effects_game(240))
  end

  private def program_of(game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  private def built(game)
    said = StringIO.new
    VBlank.build("SOUNDBANK", console: :gbc, out: said, err: said, &game).built
  rescue VBlank::StoppedByChecks
    flunk said.string
  end

  private def assert_plays_as_the_interpreter(game)
    run = GBC::CheckedRun.new
    run.run(program_of(game), frames: 90) # raises where the cartridge and the interpreter part
    begun = run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }

    assert_operator begun.uniq.size, :>, 8
  end

  def test_asks_on_a_timer_sound_as_the_interpreter_has_them
    assert_plays_as_the_interpreter(game(Rational(8000, 96)))
  end

  def test_asks_on_the_blank_sound_as_the_interpreter_has_them
    assert_plays_as_the_interpreter(game(BLANK_RATE))
  end
end
