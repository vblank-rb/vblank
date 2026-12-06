# frozen_string_literal: true

require "test_helper"

require "stringio"
require "tmpdir"

# A thing the game sorts into front-to-back order on every pass: work done before the pass's colours are.
PaletteGapThing = Struct.new(:x, :y) do
  drawn_as :palette_gap_block

  def flip_over = self.y = 127 - y
end

# A tint or fade is worked out into a copy of the colour memory and sent in the gap (GBA::PaletteShadow), so a pass
# that is late to its tint, because the game did much first, writes nothing into a picture being drawn: no row of it
# shows the old colours above and the new below, the backdrop included. This game moves colours in every way there
# is: a tint that changes every pass, and a scene that sends its own sprite colours as it takes over.
class TestPaletteWritesInTheGap < Minitest::Test
  # How many things the game sorts each pass. The more, the later in the gap the tint is reached.
  CROWDS = (70..130).step(10).to_a

  private def rom(crowd, tint_until: nil)
    built = VBlank.game "PALGAP", consoles: %i[gba], plain_ruby: :compiled do
      screen :tiled
      image(:palette_gap_block, "#" => :red) { "########\n" * 8 }
      image(:palette_gap_mark, "a" => :cyan, "b" => :magenta) { "abababab\n" * 8 }
      things = Array.new(capacity: crowd)
      draw_in_order(things)
      sprite :palette_gap_mark, at: [20, 20]
      pass = 0
      game_loop do
        pass += 1
        things << PaletteGapThing.new((pass * 13) % 200, (pass * 37) % 120) if pass <= crowd
        things.each(&:flip_over)
        tint :blue, tint_until && pass > tint_until ? 0 : (pass * 3) % 100
      end
    end
    built.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
  end

  private def colour_writes_on_drawn_rows(crowd)
    require_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "palette_gap.gba")
      rom(crowd).write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(crowd + 10)
      probe.watch_display
      probe.step(40)
      probe.display_writes.count { |write| write.kind == :colour && write.on_screen? }
    end
  end

  # The colours the game started with are still there once the tint is gone: the copy was made from the colour memory
  # as it was at power-on, and what the game wrote after went through it.
  def test_the_colors_the_game_declared_come_back_when_the_tint_goes
    require_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "palette_back.gba")
      rom(60, tint_until: 70).write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(120)
      held = probe.palette

      assert_includes held, VBlank::Graphics::Color.resolve(:cyan)
      assert_includes held, VBlank::Graphics::Color.resolve(:magenta)
      assert_includes held, VBlank::Graphics::Color.resolve(:red)
    end
  end

  private def halted_palette(tint_amount)
    require_emulator!
    built = VBlank.game "PALHALT", consoles: %i[gba], plain_ruby: :compiled do
      screen :tiled
      image(:palette_gap_mark, "a" => :cyan, "b" => :magenta) { "abababab\n" * 8 }
      sprite :palette_gap_mark, at: [20, 20]
      game_loop do
        tint :red, tint_amount
        halt
      end
    end
    rom = built.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "palette_halt.gba")
      rom.write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(30)
      probe.palette
    end
  end

  # A game that halts has no later wait to copy its last pass's colours, so it is copied where it stops.
  def test_the_colors_of_the_last_pass_before_a_halt_are_shown
    refute_equal halted_palette(0), halted_palette(50), "the tint of the last pass never reached the colour memory"
  end

  # A pass that runs on past its frame and shows its page at once (the pass ends part way down the picture)
  # leaves the colours it worked out to the next gap's copy, so a fade still moves.
  def test_a_tint_moves_in_a_game_whose_pass_always_runs_past_its_frame
    require_emulator!
    built = VBlank.game "PALLATE", consoles: %i[gba] do
      screen :bitmap, tear_free: true, late: :show_now, pace: 60
      pass = 0
      done = 0
      game_loop do
        pass += 1
        clear_screen :gray
        repeat(33_000) { done += 1 }
        tint :blue, (pass * 3) % 100
      end
    end
    rom = built.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "palette_late.gba")
      rom.write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(10)
      shown = Array.new(400) { probe.step(1) && probe.palette.hash }
      longest = shown.chunk_while { |before, after| before == after }.map(&:size).max

      # The tint steps by a few levels a pass, so a stretch of equal frames is normal; one of twice that is a copy that did not come.
      assert_operator longest, :<=, 7, "the tint stood still for #{longest} frames while every pass ran late"
    end
  end

  # The copy is begun as the gap starts, and is across within its first rows: the measurement LAST_COPY_LINE is set from.
  def test_the_copy_is_across_within_the_first_rows_of_the_gap
    require_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "palette_rows.gba")
      rom(10).write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(30)
      probe.watch_display
      spans = []
      seen = 0
      30.times do
        probe.step(1)
        rows = probe.display_writes.select { |write| write.kind == :colour }.drop(seen).map(&:row)
        seen += rows.size
        spans << rows.max - rows.min unless rows.empty?
      end

      refute_empty spans
      assert_operator spans.max, :<=, 2, "a copy took #{spans.max + 1} rows"
    end
  end

  # The copy goes across only on a frame whose colours were written: once the tint stops moving, nothing is sent.
  def test_nothing_is_copied_on_frames_where_no_colour_was_written
    require_emulator!
    built = VBlank.game "PALSTILL", consoles: %i[gba], plain_ruby: :compiled do
      screen :tiled
      image(:palette_gap_block, "#" => :red) { "########\n" * 8 }
      sprite :palette_gap_block, at: [20, 20]
      pass = 0
      game_loop do
        pass += 1
        tint :blue, 40 if pass == 5
      end
    end
    rom = built.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "palette_still.gba")
      rom.write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(30)
      probe.watch_display
      probe.step(30)

      assert_empty probe.display_writes.select { |write| write.kind == :colour }
    end
  end

  def test_a_tint_reached_late_in_a_crowded_pass_writes_no_colour_into_a_drawn_row
    written = CROWDS.to_h { |crowd| [crowd, colour_writes_on_drawn_rows(crowd)] }

    assert_equal [0], written.values.uniq, "colours reached rows of a picture being drawn: #{written}"
  end
end
