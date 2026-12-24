# frozen_string_literal: true

require "test_helper"

# `approach` and `clamp` on the Advance's cartridge, the values and the marker read in the
# emulator. What they do on every run is in
# test/all/vblank/ruby_compiler/test_approach_on_a_number.rb.
class TestApproachCartridge < Minitest::Test
  include VBlank::Console::Hardware

  # Five steps of 7, well short of both the target (200) and the limit (60).
  MID_JOURNEY = 35

  # A floor above its ceiling: every value held between 50 and 10, by the word that changes the
  # variable and by the word that hands back a new number.
  private def floor_above_its_ceiling
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      # `var`: a plain number is kept only where a loop writes it. Above that loop these clamps are
      # built as constants, and in it they are not made by the two frames this test reads.
      floor = var :floor, 50
      ceiling = var :ceiling, 10
      below = var :below, 0
      between = var :between, 30
      above = var :above, 90
      below = below.clamp(floor, ceiling)
      between = between.clamp(floor, ceiling)
      above = above.clamp(floor, ceiling)
      # `var`: a plain number is kept only where a loop writes it. Above that loop these clamps are
      # built as constants, and in it they are not made by the two frames this test reads.
      source = var :source, 0
      made = var :made, 0
      made = source.clamp(floor, ceiling)
      halt
    end
    builder.finalize_program
    builder.program
  end

  # A green marker whose x is the approached value: it starts at 0 and homes in
  # on 100, so where it ends up on screen reveals the number approach computed.
  private def marker_program(frames:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      x = 0
      f = 0
      game_loop do
        wait_vblank
        clear_screen :black
        x = x.approach(100, 7)
        draw_rect_at :x, 50, 2, 2, :green
        f += 1
        halt if f >= frames
      end
    end
    builder.finalize_program
    builder.program
  end

  # The same marker, but the step and the limit are variables, so it runs the lowering
  # that evaluates a bound instead of loading a fixed one.
  #
  # Read two moments, and pick them so no single wrong answer can pass both. Early, the
  # marker is mid-journey at a spot that is neither the target nor the limit: only the
  # right step arithmetic puts it there. Later it is pinned against the limit, so a
  # lowering that ignored the bound would sail past. A lowering that dropped the value
  # it was clamping and kept the bound would sit on the limit from the first frame, and
  # fail the early reading.
  private def limited_marker_program(frames:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      x = 0
      speed = 7
      limit = 60
      f = 0
      game_loop do
        limit += 1 if pressed(:a) # a write, so that limit is a number the game keeps
        speed += 1 if pressed(:a) # a write, so that speed is a number the game keeps
        wait_vblank
        clear_screen :black
        x = x.approach(200, speed) # a step the game holds in a variable
        x = x.clamp(0, limit)      # and a ceiling it holds in another
        draw_rect_at :x, 50, 2, 2, :green
        f += 1
        halt if f >= frames
      end
    end
    builder.finalize_program
    builder.program
  end

  # A floor above its ceiling, which bounds worked out as the game runs can reach. The value
  # is held at the floor and then at the ceiling, so the ceiling wins and the answer is the
  # ceiling wherever the value started — on both runners, for the word that changes the
  # variable and the word that hands back a new number.
  def test_a_floor_above_its_ceiling_gives_the_ceiling_on_both_backends
    names = %i[below between above made]
    backend = GBA.new
    rom = VBlank::Cartridge::ROM.assemble(backend.lower(floor_above_its_ceiling), title: "CLAMPLOHI", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 2, vars: backend.var_addresses)

    assert_equal [10, 10, 10, 10], names.map { |name| v.var(name) }, "the console"
  end

  # ---- both backends agree, on real hardware ----

  def test_marker_homes_in_on_hardware
    machine_code = VBlank::IR::Backends::GBA.new.lower(marker_program(frames: 20))
    rom = VBlank::Cartridge::ROM.assemble(machine_code, title: "APPROACH", code: "BAPP", maker: "01")

    v = assert_emulator_loads_rom(rom, frames: 22)
    assert v.green?(100, 50), "the marker reached the target on hardware"
    assert v.black?(0, 50),   "and left the start column"
  end

  def test_a_run_time_step_and_bound_agree_on_hardware
    early = rom_for(limited_marker_program(frames: 5))
    late = rom_for(limited_marker_program(frames: 20))

    v_early = assert_emulator_loads_rom(early, frames: 7)
    v_late = assert_emulator_loads_rom(late, frames: 22)

    assert v_early.green?(MID_JOURNEY, 50), "the console stepped by the same amount"
    assert v_early.black?(60, 50), "and had not reached the limit yet"
    assert v_late.green?(60, 50), "and it holds at the same limit"
  end

  private def rom_for(program)
    VBlank::Cartridge::ROM.assemble(VBlank::IR::Backends::GBA.new.lower(program),
                                    title: "APPROACH", code: "BAPP", maker: "01")
  end
end
