# frozen_string_literal: true

require "test_helper"
require "stringio"

# The routines a DOS game spends most of its time in are written as 32-bit code. In 32-bit code an
# instruction that works on 16 bits, reaches its memory by a 16-bit address or names a segment
# register carries a prefix byte, and each one costs a 486 a clock more (Intel, i486 Programmer's
# Reference Manual). So each routine's prefixed instructions are counted, as the console runs them:
# each place in it that ran, once.
class TestDOSHotLoops < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # The operand-size, address-size and segment prefixes. A repeat prefix (F2h, F3h) is part of its
  # instruction and costs no clock of its own.
  PREFIXES = [0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0x66, 0x67].freeze

  # Every byte that can come before an instruction's opcode: those, and the lock and repeat ones,
  # which are read past to find the others after them.
  REPEATS = [0xF2, 0xF3].freeze
  ANY_PREFIX = (PREFIXES + [0xF0] + REPEATS).freeze

  # The opcodes that load a segment register: MOV to one and POP into one, the 386's own two bytes.
  SEGMENT_LOADS = [0x8E, 0x07, 0x17, 0x1F].freeze
  SEGMENT_POPS = [0xA1, 0xA9].freeze

  # The operand-size and address-size prefixes alone, for a loop that also reaches the stack's
  # segment and the picture's by their names.
  SIZE_PREFIXES = [0x66, 0x67].freeze

  # The loop that draws a turned background, a screen pixel a turn.
  TURNED_PIXEL = /\Art_scenery_turned_\d+_(pixel|solid|empty)\z/

  # rt_list_get and the routines it goes through.
  LIST_READ = /\Art_list_(get|slot|slot_within|read_slot|read_two|read_four)\z/

  # rt_list_set and the routines it goes through.
  LIST_WRITE = /\Art_list_(set|slot|slot_within|write_slot|write_two|write_four)\z/

  def test_a_list_read_has_no_prefixed_instruction
    assert_empty prefixed_in(reading_lists, LIST_READ)
  end

  # A half is stored as 16 bits, which takes the operand-size prefix, and nothing else has one.
  def test_a_list_write_has_a_prefixed_instruction_only_where_it_stores_a_half
    found = prefixed_in(writing_lists, LIST_WRITE)

    assert_equal ["rt_list_write_two"], found.map { |line| line[/\A\w+/] }, found.join(", ")
  end

  def test_a_turned_background_pixel_has_no_operand_or_address_size_prefix
    rom = turning.build_rom(console: :dos, variant: VBlank::Console::NO_VARIANT, out: StringIO.new, err: StringIO.new, profile: false)

    assert_empty prefixed_in(rom, TURNED_PIXEL, SIZE_PREFIXES)
  end

  # Tiles eight and sixteen pixels wide, whose place in a tile is worked out in two ways, with tiles
  # that are see-through in places and cells with no tile.
  def test_a_turned_background_draws_as_the_interpreter_does
    [8, 16].each do |side|
      game = VBlank.game("TURNS #{side}", consoles: %i[dos]) do
        screen :rotozoom, backdrop: :gray
        image(:solid, "#" => :white) { "#{'#' * side}\n" * side }
        image(:checker, "#" => :red, "." => :transparent) do
          (["##..", "..##"].map { |run| "#{run * (side / 4)}\n" * (side / 2) }).join
        end
        image(:nothing, "." => :transparent) { "#{'.' * side}\n" * side }
        tiles :kinds, "S" => :solid, "C" => :checker, "N" => :nothing
        board = background :board, tiles: :kinds, map: Array.new(16) { |r| Array.new(16) { |c| "SCN"[(r + (c * 2)) % 3] }.join }
        step = var :step, 0
        game_loop do
          step += 1
          board.rotate!(step * 23)
          board.scale(0.5 + (step * 0.125)) if step < 16
        end
      end

      DOS::CheckedRun.new.run(game.program(console: :dos), frames: 40)
    end
  end

  # The 32-bit program is the one a plain build makes, so turning a background there is to cost no
  # more than in the 16-bit one. Counted in the time the processor was awake, a pass.
  def test_a_turned_background_is_no_slower_than_in_a_16_bit_program
    plain, sixteen = [VBlank::Console::NO_VARIANT, :sixteen_bit].map { |variant| frames_busy_a_pass(variant) }

    assert_operator plain, :<=, sixteen, "a pass is busy #{plain.round(2)} frames, and #{sixteen.round(2)} in the 16-bit program"
  end

  # A sprite's pixels and a picture's (`blit`, here held inside an area), each a screen pixel a
  # turn. The prefixes left name a segment: the picture's on the pixel's store, and inside an area
  # the stack's on the two compares with the area's edges.
  BLIT_PIXEL = /\Art_(sprite_)?blit_(pixel|next)\z/

  # What each row of a picture costs before its pixels, drawn or left out.
  BLIT_ROW = /\Art_(sprite_)?blit_(row|skip_row|draw_row)\z/

  def test_a_pictures_pixel_has_no_operand_or_address_size_prefix
    assert_empty prefixed_in(drawing_pictures, BLIT_PIXEL, SIZE_PREFIXES)
  end

  def test_a_pictures_row_has_no_operand_or_address_size_prefix
    assert_empty prefixed_in(drawing_pictures, BLIT_ROW, SIZE_PREFIXES)
  end

  def test_a_rectangles_row_has_no_prefixed_instruction
    assert_empty prefixed_in(drawing_pictures, /\Art_fill_rect_row\z/)
  end

  # Pictures and rectangles cut by an area's edges, so rows are left out as well as drawn.
  def test_pictures_cut_by_an_area_show_what_the_interpreter_shows
    DOS::CheckedRun.new.run(drawing_pictures.built.source_program, frames: 40)
  end

  # The copy of the changed rows to the card on the 320 x 240 screen, a plane at a time.
  SHOW_ROW = /\Art_show_plane_\d_row\z/

  def test_the_copy_to_the_card_of_the_320_by_240_screen_has_no_prefixed_instruction
    assert_empty prefixed_in(drawing_pictures(variant: :mode_x), SHOW_ROW)
  end

  # The 320 x 240 screen was a 16-bit program's, and this game's pass cost it about 194,000 of a
  # 486's clocks. A 32-bit program is a tenth cheaper, and is to stay so. Counted as DOSBox's
  # instructions, a clock for each prefix, and 8 more for each segment register load, which is 9
  # clocks in protected mode (Intel, i486 Programmer's Reference Manual).
  CLOCKS_A_PASS_OF_PICTURES = 180_000

  def test_a_pass_of_pictures_on_the_320_by_240_screen_costs_no_more_than_the_16_bit_program_did
    assert_operator clocks_a_pass(twelve_pictures), :<=, CLOCKS_A_PASS_OF_PICTURES
  end

  private

  # A screenful cleared, twelve pictures and a rectangle drawn each pass.
  def twelve_pictures
    VBlank.build("MXCLOCKS", console: :dos, variant: :mode_x, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      image(:dots, "#" => :red, "." => :transparent) { "########........\n" * 16 }
      x = var :x, 0
      game_loop do
        x = (x + 3) & 127
        clear_screen :blue
        12.times { |n| blit :dots, x + (n * 16), 8 + (n * 18) }
        fill_rect x, 200, 60, 30, :white
      end
    end
  end

  def drawing_pictures(variant: nil)
    VBlank.build("BLITPFX", console: :dos, variant: variant, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      image(:dots, "#" => :red, "." => :transparent) { "#.#.#.#.\n" * 8 }
      walker = sprite :dots, at: [-4, -4], over_picture: true
      x = var :x, 0
      game_loop do
        x = (x + 1) & 63
        walker.x = x - 6
        inside(0, 4, 40, 26) do
          blit :dots, x - 4, 0
          blit :dots, x, 26
          fill_rect x, 20, 20, 12, :blue
        end
      end
    end
  end

  def moving_view
    VBlank.build("ROWPFX", console: :dos, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      clear_screen :blue
      fill_rect 0, 0, 320, 8, :white
      fill_rect 40, 190, 240, 10, :red
      step = var :step, 0
      x = var :x, 0
      y = var :y, 0
      game_loop do
        step = (step + 1) & 15
        x = (step * 3) - 20
        y = 9 - step
        camera x, y
      end
    end
  end

  def turning
    VBlank.game("TURNING", consoles: %i[dos]) do
      screen :rotozoom
      image(:light, "#" => :white) { "########\n" * 8 }
      image(:dark, "#" => :blue) { "########\n" * 8 }
      tiles :checker, "L" => :light, "D" => :dark
      squares = Array.new(32) { |r| Array.new(32) { |c| (r + c).even? ? "L" : "D" }.join }
      board = background :board, tiles: :checker, map: squares
      game_loop { board.rotate!(board.angle + 2) }
    end
  end

  def frames_busy_a_pass(variant)
    rom = turning.build_rom(console: :dos, variant: variant, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, settle: 10, frames: 60)
    (1 - result.idle_share) * result.frames / result.passes
  end

  # A list of each width, each read at an index worked out as the game runs.
  def reading_lists
    VBlank.build("LISTPFX", console: :dos, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      bytes = list :bytes, capacity: 8, width: :byte, full_of: 1
      halves = list :halves, capacity: 8, width: :half, full_of: 2
      words = list :words, capacity: 8, full_of: 3
      k = var :k, 0
      total = var :total, 0
      game_loop do
        total = bytes[k] + halves[k] + words[k]
        k += 1
        k = 0 if k > 7
      end
    end
  end

  # A list of each width, each written at an index worked out as the game runs.
  def writing_lists
    VBlank.build("SETPFX", console: :dos, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      bytes = list :bytes, capacity: 8, width: :byte, full_of: 1
      halves = list :halves, capacity: 8, width: :half, full_of: 2
      words = list :words, capacity: 8, full_of: 3
      k = var :k, 0
      game_loop do
        bytes[k] = k
        halves[k] = k
        words[k] = k
        k += 1
        k = 0 if k > 7
      end
    end
  end

  # The bytes each prefixed instruction of the routines +named+ starts with, of those that ran over
  # thirty passes of +rom+, as hex: one for each place in the code, however often it ran.
  def prefixed_in(rom, named, prefixes = PREFIXES)
    code, labels, ran = ran_over_frames(rom, 30)
    inside = ran.map(&:first).select { |at| at < code.bytesize && routine_at(labels, at) =~ named }
    assert_operator inside.size, :>, 5, "the routine ran"
    prefixed = inside.select { |at| prefix_bytes(code, at).intersect?(prefixes) }.sort
    prefixed.map { |at| "#{routine_at(labels, at)}: #{code.byteslice(at, 4).unpack1('H*')}" }
  end

  # What a pass of +rom+ costs a 486 (CLOCKS_A_PASS_OF_PICTURES), the waiting left out.
  def clocks_a_pass(rom)
    profiler = VBlank::Diagnostics::DOSProfiler
    code, labels, ran, passes = ran_over_frames(rom, 120)
    clocks = ran.sum do |at, times|
      next 0 if at >= code.bytesize || routine_at(labels, at) =~ profiler::WAITS

      prefixes = prefix_bytes(code, at)
      opcode = code.getbyte(at + prefixes.size)
      loads = SEGMENT_LOADS.include?(opcode) || (opcode == 0x0F && SEGMENT_POPS.include?(code.getbyte(at + prefixes.size + 1)))
      extra = (prefixes - REPEATS).size + (loads ? 8 : 0)
      times + (prefixes.intersect?(REPEATS) ? extra : times * extra)
    end
    clocks.fdiv(passes)
  end

  # The code of +rom+, where its routines start, each place that ran over +frames+ frames with the
  # instructions run there, and the passes made.
  def ran_over_frames(rom, frames)
    profiler = VBlank::Diagnostics::DOSProfiler
    places = rom.built
    code = rom.buffer.byteslice(rom.buffer.byteslice(8, 2).unpack1("v") * 16, places.code)
    VBlank::Diagnostics::Emulator.load_dos!
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "GAME.EXE") do |core|
      waits = -> { VBlank::Diagnostics::DOSMemory.read32(core, places.waits_counted_at) }
      profiler.start_program(core, [])
      core.run_frame while core.frames < 3600 && waits.call <= 10
      core.take_processor_time
      before = waits.call
      frames.times { core.run_frame }
      [code, places.labels.sort_by(&:last), profiler.offsets_in_code(core, places, core.take_processor_time), waits.call - before]
    end
  end

  # The prefix bytes of the instruction at +at+, all of them: `36 67 8B` has two.
  def prefix_bytes(code, at)
    (at...code.bytesize).lazy.map { |index| code.getbyte(index) }.take_while { |byte| ANY_PREFIX.include?(byte) }.to_a
  end

  def routine_at(labels, at) = labels[(labels.bsearch_index { |_, start| start > at } || labels.size) - 1]&.first.to_s
end
