# frozen_string_literal: true

require "test_helper"
require "many_tiles"
require "ractor_workers"

# The line of the screen each switch of the display off was made on.
module DisplayOffLines
  # Counted from the switch on before it, where the display began its first line. The first switch
  # of all, at the start, has none before it.
  private def lines_of_offs(switches)
    line_cycles = 2 * VBlank::Console.described(:gbc).cycles_a_frame / VBlank::Console::GBCHardware::LINES
    switches.each_cons(2).filter_map do |(on_at, on), (off_at, still_on)|
      ((off_at - on_at) / line_cycles) % VBlank::Console::GBCHardware::LINES if on && !still_on
    end
  end
end

# A map put up while the game plays switches the display off where the blank cannot hold its rows.
# Off while the screen draws can damage the console (Pan Docs, "LCD Control"), and an interrupt
# can take longer than the blank has left.
class TestGBCDisplayOff < Minitest::Test
  include DisplayOffLines
  include RactorWorkers
  runs_on_the_main_ractor! # a cartridge is built with an interrupt asked for between the look and the switch

  GBC = VBlank::IR::Backends::GBC

  def test_a_map_put_up_switches_the_display_off_only_in_the_blank_though_an_interrupt_comes_there
    run = with_a_long_interrupt_before_the_switch { GBC::HeadlessRun.new.run(swapping_tall_maps, frames: 40) }
    lines = lines_of_offs(run.display_switches)

    assert_operator lines.size, :>, 5
    assert_empty lines.reject { |line| line >= VBlank::Console::GBCHardware::SCREEN_HEIGHT }
  end

  # Builds a cartridge that asks for an interrupt as the map's rows find they have to switch the
  # display off. The interrupt comes back on line 4 of the next frame where the display is still
  # on, as a long one would. The serial port's interrupt stands for it, since the game has none.
  private def with_a_long_interrupt_before_the_switch(&block)
    hardware = VBlank::Console::GBCHardware
    serial_vector = 0x58
    ask = lambda do |asm|
      [hardware::IE, hardware::IF].each do |register|
        asm.load_high(:a, register)
        asm.or_a(hardware::INT_SERIAL)
        asm.load_high(register, :a)
      end
      asm.jump_relative("rt_test_asked")
      asm.label("rt_test_long_interrupt")
      asm.push(:af)
      asm.load_high(:a, hardware::LCDC)
      asm.bit(7, :a)
      asm.jump_relative(:z, "rt_test_long_done") # off: nothing is drawn
      asm.label("rt_test_long_wait")
      asm.load_high(:a, hardware::LY)
      asm.cp_a(4)
      asm.jump_relative(:nz, "rt_test_long_wait")
      asm.label("rt_test_long_done")
      asm.pop(:af)
      asm.reti
      asm.label("rt_test_asked")
    end
    while_swapped(GBC::SM83, :new, lambda do |*arguments, **options|
      asm = __real_new(*arguments, **options)
      asm.define_singleton_method(:label) do |name|
        super(name)
        ask.call(self) if name == "rt_picture_map_rows_display_off"
      end
      asm.define_singleton_method(:reti) { here == serial_vector ? jump("rt_test_long_interrupt") : super() } if arguments.first == "vectors"
      asm
    end, &block)
  end

  # Two scenes whose maps are the console's whole grid tall, more rows than a blank holds, and a
  # recording so that the run writes down the display's switches.
  private def swapping_tall_maps
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      first_tiles = ManyTiles.declare(self, :first_tiles, 32, :red).flatten.compact
      second_tiles = ManyTiles.declare(self, :second_tiles, 32, :blue, from: 32).flatten.compact
      first_map = Array.new(32) { |row| Array.new(32) { |column| first_tiles[(row + column) % 32] } }
      second_map = Array.new(32) { |row| Array.new(32) { |column| second_tiles[(row + (2 * column)) % 32] } }
      scene(:first) { background :first_ground, tiles: :first_tiles, map: first_map }
      scene(:second) { background :second_ground, tiles: :second_tiles, map: second_map }
      blip = sample :blip, pcm: [60, -60] * 64
      passes = 0
      which = 0
      game_loop do
        passes += 1
        blip.play if passes == 2
        which ^= 1 if passes % 5 == 0
        case which
        when 0 then call :first
        when 1 then call :second
        end
      end
    end
    builder.finalize_program
    builder.program
  end
end
