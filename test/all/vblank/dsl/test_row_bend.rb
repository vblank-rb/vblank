# frozen_string_literal: true

require "test_helper"
require "differential"

# Scenes whose background bends. A bend is asked for each row, and not when its line runs, so it is
# written where the background is made: in a scene class's `initialize`.
class RowBendSeaScene < VBlank::Scene
  def initialize
    background(:sea, tiles: :stripes, map: Array.new(20) { "#" * 30 }).scroll_each_row { |row| row % 8 }
  end

  def update = nil
end

# The shore, bent by a bend of its own only where +bends+ says.
class RowBendShoreScene < VBlank::Scene
  def initialize(bends)
    shore = background(:shore, tiles: :stripes, map: Array.new(20) { "#" * 30 })
    shore.scroll_each_row { |row| (row / 4) % 8 } if bends
  end

  def update = nil
end

# How far the bars have gone, handed to a bend to read as it is now.
RowBendScrolled = Struct.new(:across)

# The row a bend was last asked, shared by the two scenes.
RowBendSeaRow = Struct.new(:row)

# The sea's row as the shore's bend finds it on its top row and on its next.
RowBendSawRows = Struct.new(:top, :next)

# A sea whose bend keeps its row in +sea+.
class RowBendKeepsRowScene < VBlank::Scene
  def initialize(sea)
    @sea = sea
    background(:sea, tiles: :stripes, map: Array.new(20) { "#" * 30 }).scroll_each_row do |row|
      @sea.row = row
      0
    end
  end

  def update = nil
end

# A shore whose bend notes the sea's row in +saw+.
class RowBendReadsRowScene < VBlank::Scene
  def initialize(sea, saw)
    @sea = sea
    @saw = saw
    background(:shore, tiles: :stripes, map: Array.new(20) { "#" * 30 }).scroll_each_row do |row|
      @saw.top = @sea.row if row == 0
      @saw.next = @sea.row if row == 1
      0
    end
  end

  def update = nil
end

# The bending games these tests play, kept once for this file and for the tests of the same
# games on the Advance's cartridge (test/lowering/gba/vblank/dsl/test_row_bend_cartridge.rb).
module RowBendGames
  # A background of narrow vertical bars. Vertical edges are what a sideways shift moves,
  # so where a row's bars land is its offset, read straight off the screen.
  private def bars_program(frames: true, &bend)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        <<~ART
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
        ART
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      instance_exec(water, &bend) if bend
      if frames
        game_loop do
          wait_vblank
        end
      else
        halt
      end
    end
    b.finalize_program
    b.program
  end

  # The bars scrolled three pixels a pass, and the block handed how far they have gone to bend
  # the rows from row 40 down back by it. Only a scroll and a bend from one pass, shown together,
  # leave those rows standing still.
  private def scroll_cancelled_by_bend(&bend)
    game = VBlank.game("CANCELBEND", consoles: [game_console]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 32 }
      scrolled = RowBendScrolled.new(0)
      water.scroll_each_row { |row| bend.call(row, scrolled) }
      game_loop do
        scrolled.across += 3
        water.scroll_to scrolled.across, 0
      end
    end
    game.program(console: game_console)
  end

  # A bend whose block counts into :asked each time it is asked for a row, under a scrolling
  # background and a moving sprite; :passes counts the passes.
  private def counting_bend_program
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      image(:bar, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:boat, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      asked = 0
      passes = 0
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      water.scroll_each_row do |row|
        asked += 1
        row % 5
      end
      boat = sprite :boat, at: [20, 40]
      game_loop do
        water.scroll_by 1, 0
        boat.move :right, by: 1
        passes += 1
      end
    end
    b.finalize_program
    b.program
  end
end

# Bending a background row by row — `background.scroll_each_row`.
#
# The console builds the screen one line at a time and re-reads where each layer sits for
# every line, so a program can give each row its own sideways offset and the picture bends.
# The interpreter has no lines and no interrupts: it paints the window row by row and reads
# the same offset per row. These assert the two produce the same picture, because the whole
# point of the feature is that the effect is a property of the program and not of the
# machine.
#
# Which way the Advance's build lowers a bend, what it costs there, and the bent rows read
# back off its cartridge are in test/lowering/gba/vblank/dsl/test_row_bend_cartridge.rb.
class TestRowBend < Minitest::Test
  include Differential
  include RowBendGames

  # A screen row as a picture: "R" where a bar covers it, "." where it does not. The bars
  # are 2 pixels of every 8, so this reads as the row's own offset directly.
  private def row_picture(interpreter, y, width = 12)
    (0...width).map { |x| interpreter.screen.pixel(x, y).to_i.zero? ? "." : "R" }.join
  end

  # --- what the block means ---

  # A sawtooth: each row one pixel further across than the row above. Reading the rows as
  # pictures says both things that can go wrong at once — the amount a row moved, and
  # which row moved by it.
  def test_each_row_is_offset_by_what_the_block_returns
    program = bars_program { |water| water.scroll_each_row { |row| row % 8 } }
    i = game_player.run(program)
    assert_equal "RR......RR..", row_picture(i, 0), "row 0 is not offset — the bars sit as drawn"
    assert_equal "R......RR...", row_picture(i, 1), "row 1 slid one pixel left"
    assert_equal "......RR....", row_picture(i, 2)
    assert_equal ".RR......RR.", row_picture(i, 7), "row 7 slid seven"
    assert_equal "RR......RR..", row_picture(i, 8), "the sawtooth restarts every 8 rows"
  end

  # A block that picks between numbers by the row: the top of the screen sits one way and the
  # bottom another, which is a title arriving in two halves.
  def test_a_block_picks_between_two_numbers_by_the_row
    program = bars_program { |water| water.scroll_each_row { |row| row >= 10 ? 2 : 0 } }
    i = game_player.run(program)
    assert_equal "RR......RR..", row_picture(i, 9), "above the line the bars sit as drawn"
    assert_equal "......RR....", row_picture(i, 10), "from the line down they slid two"
    assert_equal "......RR....", row_picture(i, 100)
  end

  def test_a_block_picks_between_three_numbers_by_the_row
    program = bars_program { |water| water.scroll_each_row { |row| row < 4 ? 0 : row < 8 ? 1 : 2 } }
    i = game_player.run(program)
    assert_equal "RR......RR..", row_picture(i, 3)
    assert_equal "R......RR...", row_picture(i, 4)
    assert_equal "......RR....", row_picture(i, 8)
  end

  # A program that never waits for the screen has no gap between frames to work its rows out
  # in, and the console then works each row out as it draws it, so the bend shows all the same.
  def test_a_program_with_no_frame_is_bent_too
    program = bars_program(frames: false) { |water| water.scroll_each_row { |row| row % 8 } }
    i = game_player.run(program)

    assert_equal "R......RR...", row_picture(i, 1), "row 1 slid one pixel left"
    assert_backends_agree(program, frames: 2, name: "BENDNOFR")
  end

  # No bend at all leaves every row where it was drawn — the feature costs nothing when
  # it is not used, and this is the baseline the tests above are measured against.
  def test_without_a_bend_every_row_sits_the_same
    i = game_player.run(bars_program)
    pictures = (0...16).map { |y| row_picture(i, y) }
    assert_equal ["RR......RR.."] * 16, pictures
  end

  # A bend on top of a scroll: the row offset is measured from wherever the background is
  # scrolled to, so a background can travel and ripple at once. Scrolled 3 and bent by 2,
  # a row sits at 5 — not at 2, which is what replacing the scroll rather than adding to
  # it would give.
  def test_a_row_offset_is_added_to_the_backgrounds_own_scroll
    scrolled_only = bars_program { |water| water.scroll_to 3, 0 }
    both = bars_program do |water|
      water.scroll_to 3, 0
      water.scroll_each_row { |_row| 2 }
    end
    bend_only = bars_program { |water| water.scroll_each_row { |_row| 2 } }

    scrolled = game_player.run(scrolled_only)
    combined = game_player.run(both)
    bent = game_player.run(bend_only)

    refute_equal row_picture(scrolled, 0), row_picture(combined, 0),
                 "the bend moved the row on top of the scroll"
    refute_equal row_picture(bent, 0), row_picture(combined, 0),
                 "...and the scroll still counts — the bend did not replace it"
    # Scrolled 3 and bent 2 is a row sitting at 5, which is the same picture as scrolling
    # 5 and not bending at all.
    assert_equal row_picture(game_player.run(bars_program { |w| w.scroll_to 5, 0 }), 0),
                 row_picture(combined, 0), "the two offsets add"
  end

  # A block that calls a routine of the game's: the routine runs as each row is worked out,
  # however the rest of the game calls it, so a build has to make it even when nothing else does.
  def test_a_routine_called_only_from_the_block_bends_the_rows
    program = bars_program do |water|
      amount = 0
      func(:pick_amount) { amount = 3 }
      water.scroll_each_row do |_row|
        call :pick_amount
        amount
      end
    end
    i = game_player.run(program)

    assert_equal ".....RR.....", row_picture(i, 0), "every row slid three, the routine's amount"
    assert_equal ".....RR.....", row_picture(i, 9)
  end

  # --- the console and the interpreter draw the same picture ---

  # Every one of the 38,400 pixels, for a bend that varies down the screen. This is the
  # assertion that settles the hardware detail the feature turns on: the console writes a
  # row's offset in the gap after the previous line, so the framework has to write row
  # N+1's offset while line N is finishing, and wrap that round at the bottom of the frame
  # so the very top row is bent like the rest. Get either wrong and rows shift by one here.
  def test_the_console_and_the_interpreter_bend_the_same_rows
    assert_backends_agree(bars_program { |water| water.scroll_each_row { |row| row % 8 } },
                          frames: 4, name: "BEND")
  end

  # A travelling ripple: a sine table read at an index the program moves every frame — the
  # real shape of the effect, and the one an animated bend has to get right, since a still
  # bend looks the same whichever frame you read it on.
  #
  # It is compared with the console run one frame longer, which is what a tiled program
  # needs anyway (Differential::BOOT_FRAMES). The sweep below is what establishes the
  # pairing rather than assuming it, which is the point: this is measured, like BOOT_FRAMES
  # itself, and not worked out from first principles.
  private def ripple_program
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        <<~ART
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
        ART
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      ripple = table :ripple, (0...64).map { |i| (Math.sin(i * 2 * Math::PI / 64) * 3).round }
      phase = 0
      water.scroll_each_row { |row| ripple[(row - phase) % 64] }
      game_loop { phase += 1 }
    end
    b.finalize_program
    b.program
  end

  def test_a_travelling_ripple_agrees_across_backends
    assert_backends_agree(ripple_program, frames: 4, name: "RIPL")
  end

  # The same, frame after frame. One frame agreeing could be a coincidence of where the
  # wave happened to sit; four consecutive frames agreeing is the two backends animating
  # together. This is also what proves the interpreter repaints a bending background every
  # frame — before it did, its picture froze after the first and only this test noticed.
  def test_the_ripple_agrees_frame_after_frame
    (2..5).each { |f| assert_backends_agree(ripple_program, frames: f, name: "RIP#{f}") }
  end

  # A bend and a moving sprite, which is the pairing a game actually writes — a boat on
  # rippling water, a jellyfish drifting over a lake. Both halves agreed on their own long
  # before this test: what it watches is that they agree at the same moment.
  #
  # They did not. A sprite is placed in the gap between frames, so it shows what the last
  # body did; the rows used to be worked out while the picture was being drawn, so they
  # showed what this body had just done — one frame further on. No frame count lined both
  # up, so the strongest test in the project could not be pointed at the combination at all.
  # Working the rows out in the gap, beside the sprites, is what put them in step.
  private def ripple_and_sprite_program(layers: 1)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        <<~ART
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
        ART
      end
      image(:boat, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      ripple = table :ripple, (0...64).map { |i| (Math.sin(i * 2 * Math::PI / 64) * 3).round }
      phase = 0
      layers.times do |i|
        water = background :"water#{i}", tiles: :stripes, map: Array.new(20) { "#" * 30 }
        water.scroll_each_row { |row| ripple[(row - phase + (i * 7)) % 64] }
      end
      boat = sprite :boat, at: [20, 40]
      game_loop do
        phase += 1
        boat.move :right, by: 4
      end
    end
    b.finalize_program
    b.program
  end

  # A block that counts is asked once for every row, once a frame, on both: the console works
  # the rows out in the gap between frames and nowhere else, so a block that changes the game
  # (counts, rolls a random number) has to be asked as often on the interpreter or the two
  # play different games. The background scrolls and a sprite moves, which are the things that
  # once had the interpreter asking again. A console that places a pass before its wait is asked
  # at the wait before the first pass too, for the frame that shows it.
  def test_a_block_is_asked_once_for_every_row_each_frame
    i = game_player.run(counting_bend_program, frames: 8)
    rows = described_game_console.screen_height # 160 on the Advance
    rounds = i[:passes] + 1 - framework_drawing_lag

    assert_operator i[:passes], :>, 3, "the game should have played a few passes"
    assert_equal rows * rounds, i[:asked], "#{rows} a pass, a row of the screen each"
  end

  def test_a_bend_and_a_moving_sprite_agree_frame_after_frame
    (2..5).each { |f| assert_backends_agree(ripple_and_sprite_program, frames: f, name: "BSP#{f}") }
  end

  # A bend and a scroll together, across backends: the console applies the scroll once a
  # frame at the frame boundary and the row offset per line, and those two writes go to
  # the same register — so this is where they could fight.
  def test_a_bend_over_a_scrolled_background_agrees_across_backends
    program = bars_program do |water|
      water.scroll_by 5, 0
      water.scroll_each_row { |row| row % 4 }
    end
    assert_backends_agree(program, frames: 4, name: "BSCR")
  end

  # A scroll and a bend changed on one pass show on one frame, as a logo split in two slides as one
  # picture: the bent rows stay where they are, frame after frame, while the rest move.
  private def assert_bent_rows_stand_still(program)
    red = VBlank::Graphics::Color.resolve(:red)
    (3..7).each do |frames|
      screen = game_player.run(program, frames: frames).screen

      assert_equal red, screen.pixel(1, 60), "the bent row's bar is where it started on frame #{frames}"
      refute_equal red, screen.pixel(4, 60), "and only there on frame #{frames}"
    end
  end

  # Every row of a band has one answer, so a build may ask the block once a band (RowBends#bands).
  def test_a_bend_in_bands_shows_on_the_frame_of_the_scroll_it_goes_with
    program = scroll_cancelled_by_bend { |row, scrolled| row >= 40 ? scrolled.across * -1 : 0 }

    assert_bent_rows_stand_still(program)
  end

  # A block that works on the row itself is asked for every row.
  def test_a_bend_of_every_row_shows_on_the_frame_of_the_scroll_it_goes_with
    program = scroll_cancelled_by_bend { |row, scrolled| (row >= 40 ? scrolled.across * -1 : 0) + ((row % 2) * 0) }

    assert_bent_rows_stand_still(program)
  end

  # --- bends in scenes ---

  # A scene whose background bends, away to a scene with a background of its own and back. Each
  # background is drawn with its own bend or with none, so the second scene's sits flat, and the
  # first comes back bent as it was. A scene's background goes up as the scene arrives, with the
  # screen on and the bend running, which a background declared outside any scene never does.
  # With +second_bends+ the shore bends too, by a bend of its own, on the same layer of the
  # console the sea is shown on. The same with more bends than there are copying engines, which
  # needs more backgrounds up at once than a Game Boy Color shows, is in
  # test/console/gba/vblank/dsl/test_row_bend_on_the_advance.rb.
  private def bending_scenes_program(second_bends: false)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        <<~ART
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
          ##......
        ART
      end
      tiles :stripes, "#" => :bar
      state = 0
      passes = 0
      sea = scene RowBendSeaScene
      shore = scene RowBendShoreScene, second_bends
      game_loop do
        passes += 1
        if state == 0
          sea.update
          state = 1 if passes == 3
        else
          shore.update
          state = 0 if passes == 6
        end
      end
    end
    b.finalize_program
    b.program
  end

  # Every frame of the sea (1-3), the shore (4-6) and the sea again: the first frame of each scene
  # is the one a bend switching over gets wrong.
  SCENE_FRAMES = (1..9).to_a.freeze

  def test_a_bent_scene_and_a_flat_one_agree_across_backends
    assert_backends_agree(bending_scenes_program, frames: SCENE_FRAMES, name: "BSCN")
  end

  def test_two_scenes_each_bending_their_own_background_agree_across_backends
    assert_backends_agree(bending_scenes_program(second_bends: true), frames: SCENE_FRAMES, name: "BSC2")
  end

  # --- guardrails ---

  # A bitmap screen has no background layer to bend — its picture is pixels the program
  # drew. Saying so is a friendly error, not a silently still screen.
  def test_bending_a_bitmap_screen_is_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :bitmap
        image(:t, "#" => :red) { (["#" * 8] * 8).join("\n") }
        tiles :ts, "#" => :t
        bg = background :bg, tiles: :ts, map: Array.new(20, "#" * 30)
        bg.scroll_each_row { |row| row }
      end
    end
    assert_match(/screen :tiled/, err.message)
    assert_match(/scroll_each_row/, err.message)
  end

  def test_scroll_each_row_without_a_block_is_a_friendly_error
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        image(:t, "#" => :red) { (["#" * 8] * 8).join("\n") }
        tiles :ts, "#" => :t
        background(:bg, tiles: :ts, map: Array.new(20, "#" * 30)).scroll_each_row
      end
    end
    assert_match(/needs a block/, err.message)
  end

  # --- a block that does more ---

  # A block that sets a variable as well as answering is fed the same way as one that only
  # answers (test_row_bend_cartridge.rb asks the build which way), and it draws the same
  # picture it drew when it ran per line: the block's statements run once per row wherever
  # they run, so the row a statement works out is the row it lands on. Every pixel, against
  # the interpreter, which runs that block per row of its own.
  def test_a_block_that_does_more_bends_the_same_rows
    program = bars_program do |water|
      shift = 0
      water.scroll_each_row do |row|
        shift = row % 8
        shift
      end
    end
    assert_backends_agree(program, frames: 4, name: "BUSY")
  end

  # --- the order the rows are asked in ---

  # A block may read another bend's row. The interpreter asks every bend's top row first
  # (Reference#work_out_bends), each leaving its row at nought, and then the rest of each bend in
  # turn. So the shore's bend, asked its top row, finds the sea's row at nought, and asked its
  # next row finds the last row the sea's block was asked: the height less one. The block keeps
  # the row it was given, not the interpreter's own row, which ends at the height. The two
  # backgrounds are in scenes of their own, so a console showing one background at a time bends
  # both.
  def test_a_bend_reading_another_bends_row_finds_the_row_it_was_last_asked
    b = Builder.new
    b.instance_eval do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      sea_row = RowBendSeaRow.new(0)
      saw = RowBendSawRows.new(-1, -1)
      sea = scene RowBendKeepsRowScene, sea_row
      shore = scene RowBendReadsRowScene, sea_row, saw
      state = 0
      game_loop do
        state += 1 if pressed(:a) # a write, so that state is a number the game keeps
        if state == 0
          sea.update
        else
          shore.update
        end
      end
    end
    b.finalize_program
    run = game_player.run(b.program, frames: 4)

    assert_equal [0, VBlank::Console.described(game_console).screen_height - 1], [run[:saw_top], run[:saw_next]]
  end

  # A bend written for a name the game never declares as a background bends nothing: the interpreter
  # has no rows of it to work out. The DSL only bends a declared background, so the bend is written
  # in the program's own steps.
  def test_a_bend_of_a_background_never_declared_bends_nothing
    program = bars_program do |_water|
      ensure_var(:ghost_row)
      record(VBlank::IR::Build.scroll_rows(:ghost, row: :ghost_row,
                                           offset: VBlank::IR::Build.binop(:%, VBlank::IR::Build.var_ref(:ghost_row), 8)))
    end
    i = game_player.run(program)

    assert_equal ["RR......RR.."] * 4, (0...4).map { |y| row_picture(i, y) }
    assert_backends_agree(program, frames: 4, name: "GHOST")
  end

  # A block that calls a routine which is itself waiting. The rows are worked out at the frame
  # boundary, which here comes inside :walk's own loop, and the block calls :walk again. Each call
  # counts its own turns, as the interpreter's does, so the walk that waited goes on from its own
  # turn and finishes its four steps before the game counts a walk.
  def test_a_call_the_block_interrupted_carries_on_where_it_was
    b = Builder.new(options: VBlank::Cartridge::Options.new(frame_sync: :manual))
    b.instance_eval do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      waiting = 0
      steps = 0
      walks = 0
      answered = 0
      func(:walk) do
        repeat(4) do
          steps += 1
          wait_vblank if waiting == 1
        end
      end
      water.scroll_each_row do |row|
        if row == 0
          waiting = 0
          call :walk
          waiting = 1
          answered += 1
        end
        0
      end
      game_loop do
        waiting = 1
        call :walk
        walks += 1
        wait_vblank
      end
    end
    b.finalize_program
    run = game_player.run(b.program, frames: 10)

    # Each boundary is answered with a walk of four steps (one more of them by the tenth frame on a
    # console that works the rows out before its wait); the game's own walks take a step a frame and
    # a frame more to count: two finished and a step into the third. A walk that lost its own count
    # would have finished early, and more of them.
    game_steps = run[:steps] - (4 * run[:answered])
    assert_equal [9, 2], [game_steps, run[:walks]]
  end

  # A bent background beside a status bar used to disagree on the Color: the bar's two rows sat
  # below a field whose rows each scroll by their own amount. The checked run compares the
  # picture each pass, so each tile has one blue column on red or white, which a row moved by the
  # wrong amount shows. The field's first rows are moved apart; the bar's rows are not moved.
  def test_a_bent_background_leaves_the_status_bar_below_it_unbent
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: game_console))
    b.instance_eval do
      screen :tiled
      image(:cell, "#" => :blue, "." => :red) { (["#......."] * 8).join("\n") }
      image(:bar, "#" => :blue, "." => :white) { (["#......."] * 8).join("\n") }
      tiles :cells, "#" => :cell
      tiles :bar_tiles, "#" => :bar
      field = background :field, tiles: :cells, map: Array.new(18) { "#" * 30 }
      field.scroll_each_row { |row| row % 4 }
      status_bar :score, tiles: :bar_tiles, map: ["#" * 30] * 2, top: screen_height - 16
      game_loop { }
    end
    b.finalize_program
    screen = game_player.run(b.program, frames: 10).screen
    first_blue = ->(y) { (0...8).find { |x| screen.pixel(x, y) == VBlank::Graphics::Color.resolve(:blue) } }

    refute_equal first_blue.call(0), first_blue.call(1), "the field's rows are moved by different amounts"
    assert_equal [0, 0], [screen.height - 15, screen.height - 13].map(&first_blue), "the bar's rows are not moved"
  end
end
