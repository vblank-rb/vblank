# frozen_string_literal: true

require "test_helper"
require "native_comparison"

# What a desktop build refuses, and that it says so in plain words before anything is written.
class TestNativeRefusals < Minitest::Test
  include NativeComparison

  LoweringError = VBlank::IR::Backends::Computer::LoweringError

  # Bytes of the console's own machine code only mean something on the console.
  def test_raw_machine_code_is_refused_by_name
    program = program_of do
      entry { nop }
    end

    error = assert_raises(LoweringError) { Native.new.lower(program) }
    assert_includes error.message, ":raw"
  end

  # The desktop build reads every player a game can name, so a game that says it takes the most
  # is written, as the browser build's is (test_js_lowering.rb).
  def test_a_game_for_sixteen_players_is_written
    builder = Builder.new(options: VBlank::Cartridge::Options.new(players: VBlank::IR::Buttons::MOST_PLAYERS))
    builder.instance_eval { game_loop { halt if pressed(:a, player: 16) } }
    builder.finalize_program

    assert_includes Native.new.lower(builder.program), "rg_pressed_by"
  end

  def test_two_players_play_as_on_the_interpreter
    program = program_of do
      second = 0
      either = 0
      connected = 0
      game_loop do
        second += 1 if held(:left, player: 2)
        either += 1 if pressed(:a, player: :any)
        connected = players_connected
      end
    end

    buttons = { 2 => %i[a], 3 => %i[p2_left], 4 => %i[p2_left p2_a], 5 => [] }
    finished = assert_native_matches_reference(program, frames: 6, buttons: buttons)
    assert_equal 2, finished.variables[:connected]
  end

  # A song with more parts on the square wave than the console has such voices stops the program
  # that plays it, saying so. Only a song built by hand can be one: a game's own is refused before
  # this, by the checks a cartridge build makes.
  def test_a_song_with_three_square_parts_stops_the_program
    part = VBlank::Audio::Music::Part.new(events: [[0, 262]])
    program = VBlank::IR::Build.program(
      VBlank::IR::Build.song(:crowd, total_frames: 10, voices: [part, part, part]),
      VBlank::IR::Build.play_song(:crowd),
      VBlank::IR::Build.loop_(VBlank::IR::Build.wait_vblank)
    )

    error = assert_raises(VBlank::IR::ProgramError) { Native::HeadlessRun.new.run(program, frames: 3) }
    assert_match(/more parts on the square wave than the 2 there are/, error.message)
  end

  # A run of sprites drawn in an order the game works out is swapped into the frame by position,
  # and the desktop build places its sprites by name. Those are the same thing in every game the
  # builder makes; a tree where they are not is refused rather than drawn some other way.
  def test_a_draw_order_whose_sprites_are_not_side_by_side_is_refused
    program = with_draw_orders_written_by_hand(three_sprites_and_a_list) { |names| [[[names[0], names[2]], :order]] }

    error = assert_raises(LoweringError) { Native.new.lower(program) }
    assert_match(/not side by side/, error.message)
  end

  def test_a_sprite_in_two_draw_orders_is_refused
    program = with_draw_orders_written_by_hand(three_sprites_and_a_list) do |names|
      [[names[0, 2], :order], [names[1, 2], :order]]
    end

    error = assert_raises(LoweringError) { Native.new.lower(program) }
    assert_match(/in two runs/, error.message)
  end

  # The desktop build checks a game the way the cartridge build does, so a game the console
  # would refuse is refused here too, by the same friendly error.
  def test_a_game_the_cartridge_build_refuses_is_refused_for_the_desktop
    game = VBlank.game("REFUSED", consoles: %i[gba]) do
      screen :tiled
      game_loop { pixel 10, 10, :red } # painting on a tiled screen: a black screen on the console
    end

    assert_raises(VBlank::ROMError) { Native.new.checked_program(game, err: nil) }
  end

  # A routine nothing calls is left out of the C altogether, so a table only it reads cannot
  # leave an unused table behind for the compiler to stop on.
  def test_a_routine_nothing_calls_leaves_nothing_behind
    program = program_of do
      odd = table :odd, [1, 2, 3]
      n = 0
      func(:helper) { n = odd[n] }
      func(:never) { call :helper }
      game_loop { n += 1 }
    end

    assert_native_matches_reference program, frames: 2
  end

  # The runtimes count the sound driver's timer in whole units of one size, a frame in a 32-bit number. At
  # 300.01 wakes a second on the Advance a wake is 1,677,721,600/30,001 cycles, so a frame would be 280,896
  # times 30,001 units, too many. A wake of 55,922 whole cycles, the nearest, is 300.011 wakes a second,
  # which the build names.
  def test_a_timer_too_fine_for_the_runtimes_names_the_nearest_rate_that_fits
    error = assert_raises(LoweringError) { Native.new.lower(timer_program(interrupts_per_second: Rational(30_001, 100))) }

    assert_match(/300\.01 times a second/, error.message)
    assert_match(/300\.011/, error.message)
  end

  # A wake of whole cycles fits, but a first wake 1/30,001 of a second in is 16,777,216/30,001 cycles, which
  # needs the same unit as above: the build names a first wake on a whole cycle, 559 of them.
  def test_a_first_wake_between_two_cycles_names_one_on_a_whole_cycle
    between = timer_program(interrupts_per_second: Rational(16_777_216, 55_922), first_wake_at: Rational(1, 30_001))
    error = assert_raises(LoweringError) { Native.new.lower(between) }

    assert_match(/whole cycle/, error.message)
    assert_match(%r{559r / 16777216}, error.message)
  end

  # JavaScript keeps the first wake's distance in a number exact only below 2**53 units, so every computer
  # build refuses a first wake later than that. At 16,777,216 / 55,922 wakes a second a unit is a cycle, and
  # 2**53 cycles are 536,870,912 seconds.
  def test_a_first_wake_too_late_for_the_runtimes_is_refused
    late = timer_program(interrupts_per_second: Rational(16_777_216, 55_922), first_wake_at: 536_870_912)
    error = assert_raises(LoweringError) { Native.new.lower(late) }
    assert_match(/first wake/, error.message)
    assert_match(/536870911/, error.message)

    Native.new.lower(timer_program(interrupts_per_second: Rational(16_777_216, 55_922), first_wake_at: 536_870_911))
  end

  private

  # A game on the Advance whose sound driver wakes on a timer of the given settings, with a sound effect.
  def timer_program(**driver)
    chime = VBlank::Audio::Score.new(tempo: 125, length: 2, plays_once: true,
                                     parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5)])])
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    builder.instance_eval do
      enable_sound
      sound_driver(**driver)
      effects = sound_effects :sfx, { chime: chime }
      game_loop { effects.play :chime }
    end
    builder.finalize_program
    builder.program
  end

  def three_sprites_and_a_list
    program_of do
      screen :tiled
      image :dot, "#" => :red do "########\n" * 8 end
      %i[one two three].each_with_index { |name, i| sprite name, at: [10 * i, 10], facing: { down: :dot } }
      list :order, capacity: 4, width: :byte
      game_loop {}
    end
  end
end
