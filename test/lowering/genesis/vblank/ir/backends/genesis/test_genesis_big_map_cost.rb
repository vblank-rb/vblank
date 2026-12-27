# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# A map bigger than a plane, on the Sega Genesis (Runtime::BigMaps), costs what the chip's way of
# scrolling one costs: the map stays in the cartridge, the plane is a ring round the view, and as
# the view crosses a cell the one column or row coming into view is written into it in the blank,
# the column with the chip's address moving a plane row on after each word (plutiedev, "Scrolling";
# the VDP's register 15, auto-increment). A column is the plane's 32 or 64 words and a row its 64,
# and a view standing still writes nothing. A line of the screen is 488 of the processor's cycles,
# the blank 38 lines of the 262 of a frame, and the budgets below are lines.
class TestGenesisBigMapCost < Minitest::Test
  # A recording of a square wave, looping, so a game has one playing.
  WAVE = (([100] * 15) + ([-100] * 15)).freeze

  FRAMES = 60
  JUMP_PASS = 5 # the pass a game that jumps once jumps in
  LINES_A_FRAME = 262

  # A map 300 cells across and 200 down of cells scattered between two colors, its view moving
  # +across+ and +down+ pixels a pass from a little inside it, or jumping to and from its far corner
  # every +jump+ passes. +layers+ two shows a second such map in front of it, two cells in three of
  # it empty, so both are seen. +sounding+ plays a recording. +crowd+ is all 80 sprites the console
  # shows, standing still over the maps (or that many of them). +heroes+ 64x64 sprites show a new
  # one of 30 pictures every pass, too many for video memory, so each is copied in as it is shown.
  # +once+ is a pass in which the view jumps, and no other.
  def self.big_map_game(across: 0, down: 0, jump: nil, once: nil, layers: 1, sounding: false, crowd: false, heroes: 0)
    walk = Array.new(heroes.zero? ? 0 : 30) { |i| [:"walk#{i}", TestGenesisBigMapCost.dotted(i)] }
    VBlank.game("BIG MAP COST", consoles: %i[genesis]) do
      screen :tiled
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      walk.each { |name, art| image(name, "#" => :green, "." => :red) { art } }
      tiles :ground, "#" => :green_tile, "r" => :red_tile
      random = Random.new(3)
      map = Array.new(200) { Array.new(300) { random.rand(2).zero? ? "#" : "r" }.join }
      ground = background :ground, tiles: :ground, map: map
      front = background :front, tiles: :ground, map: TestGenesisBigMapCost.holed(map.reverse) if layers == 2
      sample(:clip, pcm: WAVE, rate: 13_000).play(loop: true) if sounding
      standing = crowd == true ? 80 : crowd || 0
      standing.times { |i| sprite :"crowd#{i}", image: :green_tile, at: [(i % 10) * 32, (i / 10) * 24] }
      heroes.times { |i| sprite :"walker#{i}", frames: walk.map(&:first), rate: 1, at: [20 + (i * 96), 8] }
      x = 8
      y = 8
      passes = 0
      game_loop do
        passes += 1
        x += across
        y += down
        if (jump && passes % jump == 0) || passes == once
          x = x < 1000 ? 1800 : 8
          y = y < 700 ? 1200 : 8
        end
        ground.scroll_to x, y
        front.scroll_to x, y if layers == 2
      end
    end
  end

  # A 64x64 picture of dots scattered between two colors, a different one for each +seed+.
  def self.dotted(seed)
    random = Random.new(100 + seed)
    Array.new(64) { Array.new(64) { random.rand(2).zero? ? "#" : "." }.join }.join("\n")
  end

  # +map+ with two cells in three left empty.
  def self.holed(map)
    random = Random.new(4)
    map.map { |row| row.each_char.map { |cell| random.rand(3).zero? ? cell : " " }.join }
  end

  private def game(**how) = TestGenesisBigMapCost.big_map_game(**how)

  private def built(game) = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)

  private def profile(game) = built(game).profile(out: StringIO.new, frames: FRAMES)

  # The lines of a frame the game is at work, over passes after JUMP_PASS.
  private def busy_lines(game)
    result = built(game).profile(out: StringIO.new, frames: FRAMES, settle: JUMP_PASS * 2)
    (1 - result.idle_share) * LINES_A_FRAME
  end

  # Which copy of the heroes' pictures the screen is drawn from after the jump: 1 for the second.
  private def second_copy_shown(game)
    rom = built(game)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "COPY.bin")
      rom.write(path)
      probe = VBlank::Diagnostics::GenesisProbe.new(path)
      probe.step(JUMP_PASS * 6)
      probe.read16(rom.built.work_memory[VBlank::IR::Backends::Genesis::Lowering::PoseRooms::SECOND_SHOWN])
    end
  end

  # The routines that send the columns and rows gathered in the pass to the planes, in the blank.
  BLANK_ROUTINES = /\Art_(big_(upload|column_sent|row_sent|rows_copied|cells_(entry|sent))|vram_copy)/

  # The lines of a frame the runtime's routines for big maps take, [in the pass, in the blank]. A
  # game with no other map also copies with the chip (rt_vram_copy) only for a big one.
  private def big_map_lines(result)
    spent = result.runtime.select { |each| each.routine.to_s.match?(/\Art_(big|vram_copy)/) }
    blank, pass = spent.partition { |each| each.routine.to_s.match?(BLANK_ROUTINES) }
    [pass, blank].map { |part| part.sum(&:share) * LINES_A_FRAME }
  end

  private def assert_lines(game, most_pass:, most_blank:)
    pass, blank = big_map_lines(profile(game))

    assert_operator pass, :<=, most_pass, "the pass takes #{pass.round(1)} lines"
    assert_operator blank, :<=, most_blank, "the blank takes #{blank.round(1)} lines"
  end

  # A view standing still works out the cell it is in and finds it the same, and the blank finds
  # nothing to send.
  def test_a_still_view_costs_a_line
    assert_lines(game, most_pass: 1, most_blank: 0.5)
  end

  # A column is 29 cells, each a few instructions to gather, and the plane's 32 words written down
  # the plane. A game spends them once for every 8 pixels its view moves across.
  def test_a_column_a_pass_takes_a_few_lines
    assert_lines(game(across: 8), most_pass: 7, most_blank: 3)
  end

  # A row is 41 cells gathered in a few runs, and 64 words written as one.
  def test_a_row_a_pass_takes_a_few_lines
    assert_lines(game(down: 8), most_pass: 6, most_blank: 3)
  end

  def test_a_column_and_a_row_a_pass_take_both
    assert_lines(game(across: 8, down: 8), most_pass: 11, most_blank: 5)
  end

  def test_a_column_and_a_row_a_pass_under_a_recording
    assert_lines(game(across: 8, down: 8, sounding: true), most_pass: 11, most_blank: 5)
  end

  # A jump works out 29 rows of 42 cells with each row's setup done once for the view, so the pass
  # is little more than the copy itself. The chip's own copy then sends the plane's rows inside the
  # blank's 38 lines, with room beside it for the sprites (80 of them are under 3 lines of that
  # copy) and colors (128 bytes).
  def test_a_jump_sends_the_view_inside_the_blank
    assert_lines(game(jump: 1), most_pass: 55, most_blank: 25)
  end

  # While a recording plays, the chip's copy would hold the sound processor off the cartridge
  # (docs/genesis/dma-and-the-sound-processor.md), so the processor writes the view, only the cells
  # the screen can show. It starts in the blank and goes down the plane ahead of the line being
  # drawn, which the test of the frames shown below holds it to.
  def test_a_jump_under_a_recording_stays_ahead_of_the_screen
    assert_lines(game(jump: 1, sounding: true), most_pass: 55, most_blank: 75)
  end

  # A jump works the whole view out in the pass, as the console's own games redraw a whole screen
  # when the view moves to another place, and every pass keeps to one frame even jumping every one.
  def test_a_jump_every_pass_keeps_to_one_frame_a_pass
    [{}, { sounding: true }].each do |how|
      assert_equal({ 1 => FRAMES }, profile(game(jump: 1, **how)).passes_by_frames, how.inspect)
    end
  end

  # Two big maps jumping at once, now and then, as a game does between places.
  def test_two_maps_jumping_at_once_keep_to_one_frame_a_pass
    [{}, { sounding: true }].each do |how|
      assert_equal({ 1 => FRAMES }, profile(game(jump: 20, layers: 2, **how)).passes_by_frames, how.inspect)
    end
  end

  # A jump under sprites whose pictures are copied in is shown a frame late, from a second copy
  # of those pictures in video memory (Lowering::PoseRooms). From then on the sprites are drawn
  # from that copy, and a pass costs what it did before.
  def test_a_pass_after_a_held_back_jump_costs_what_one_before_it_did
    [1, 3].each do |heroes|
      how = { layers: 2, crowd: 50, heroes: heroes }
      assert_equal 1, second_copy_shown(game(once: JUMP_PASS, **how)), "#{heroes} heroes: the jump was not held back"

      before = busy_lines(game(**how))
      after = busy_lines(game(once: JUMP_PASS, **how))

      assert_operator after - before, :<=, 1, "#{heroes} heroes: #{before.round(1)} lines before, #{after.round(1)} after"
    end
  end

  # --- what the screen shows ---

  FRAMES_WATCHED = 20

  # Every frame the console shows of a view that jumps and walks is one the interpreter showed,
  # none before the one shown last: no frame is half the old view and half the new. The blank
  # has each row of a new view in before the screen comes to draw it, even where the processor
  # writes it.
  def test_no_frame_shows_a_view_half_drawn
    [{}, { sounding: true }, { layers: 2 }, { layers: 2, sounding: true }, { layers: 2, crowd: true }].each do |how|
      assert_every_frame_is_the_interpreters(game(across: 8, down: 8, jump: 5, **how), how)
    end
  end

  private

  def assert_every_frame_is_the_interpreters(game, how)
    wanted = interpreter_pictures(game)
    shown = console_pictures(game).drop_while { |picture| picture.uniq == [wanted_black] }
    at = 0

    refute_empty shown, "the console showed no picture"
    shown.each_with_index do |picture, frame|
      found = wanted.drop(at).index(picture)
      assert found, "#{how.inspect}: frame #{frame + 1} of the console's pictures is none the interpreter showed"
      at += found
    end
  end

  def wanted_black = VBlank::Testing.shown(:black)

  # The colour in the middle of each 8 pixels of the screen, 40 across and 28 down.
  def dot_colors = Array.new(28) { |row| Array.new(40) { |column| yield((column * 8) + 4, (row * 8) + 4) } }.flatten

  def interpreter_pictures(game)
    reference = VBlank::IR::Backends::Reference.new
    pictures = []
    reference.each_vblank { pictures << dot_colors { |x, y| VBlank::Testing.shown(reference.screen.pixel(x, y)) } }
    reference.run(game.program(console: :genesis), frames: FRAMES_WATCHED)
    pictures
  end

  # The console's picture on each of its first frames. Before the game has set the video chip up
  # it draws a narrower, black screen, read as black.
  def console_pictures(game)
    reader = VBlank::Diagnostics::Verifier.new(built(game), frames: 1)
    Array.new(FRAMES_WATCHED) do
      set_up = reader.screen_width == VBlank::Console::GENESIS.screen_width
      dot_colors { |x, y| set_up ? reader.pixel_gba(x, y) : wanted_black }.tap { reader.step(1) }
    end
  end
end
