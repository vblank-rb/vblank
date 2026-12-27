# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What a Super Nintendo cartridge draws on a tiled screen is what the interpreter draws, pixel for
# pixel, after every pass (SNES::CheckedRun): its backgrounds — put up, scrolled, a cell changed, a
# map handed over — and its sprites, moving, off every edge and back. Colours are picked so that a
# tile drawn from the wrong palette or a sprite one row out shows as a pixel in the wrong place.
class TestSNESPicture < Minitest::Test
  SNES = VBlank::IR::Backends::SNES

  def test_a_sprite_moving_off_every_edge_is_drawn_where_the_interpreter_draws_it
    run = checked(frames: 100) do
      screen :tiled
      image :ship, "." => :transparent, "r" => :red, "g" => :green, "b" => :blue, "w" => :white do
        <<~ART
          rrrrrrrrgggggggg
          r..............g
          r..wwww........g
          r..............g
          bbbbbbbbbbbbbbbb
        ART
      end
      ship = sprite :ship, at: [0, 0]
      x = -20
      y = -10
      laps = 0
      game_loop do
        x += 7
        y += 6
        if x > 270
          x = -30
          laps += 1
        end
        y = -12 if y > 236
        ship.move_to x, y
      end
    end

    assert_operator run[:laps], :>=, 2, "the ship went off the right edge and came back from the left twice"
  end

  # Two backgrounds, the front one see-through in places, and cells changed on both: on the back
  # one's 64×64 map, cells in each of its four 32×32 screens, scrolled into view.
  def test_two_backgrounds_and_cells_in_every_screen_of_a_big_map
    big = "#{(['#' * 64] * 64).join("\n")}\n"
    run = SNES::CheckedRun.new
    run.input_each_frame { |frame| frame == 3 ? [:a] : [] }
       .run(program_of do
         screen :tiled
         image(:wall, "#" => :gray) { "########\n" * 8 }
         image(:hole, "." => :transparent, "o" => :red) { "o......o\n" * 8 }
         image(:gem, "g" => :green) { "gggggggg\n" * 8 }
         tiles :back, "#" => :wall, "g" => :gem
         tiles :front, "o" => :hole, "g" => :gem
         back = background :back, tiles: :back, map: big
         front = background :front, tiles: :front, map: "#{'o' * 32}\n" * 32
         changed = 0
         game_loop do
           if pressed(:a)
             back.set_tile 40, 40, "g"
             back.set_tile 33, 2, "g"
             back.set_tile 2, 35, "g"
             front.set_tile 3, 3, "g"
             changed = 1
           end
           back.scroll_to 200, 200
         end
       end, frames: 8)

    assert_equal 1, run[:changed]
  end

  def test_several_sprites_overlap_the_later_one_in_front
    run = checked(frames: 12) do
      screen :tiled
      image(:block, "#" => :yellow) { "########\n" * 8 }
      image(:bar, "#" => :magenta) { "################\n" * 4 }
      a = sprite :block, at: [20, 20]
      b = sprite :bar, at: [16, 22]
      t = 0
      game_loop do
        t += 1
        a.move_to 20 + t, 20
        b.move_to 16 + t, 22
      end
    end

    # The bar, declared second, crosses the block's middle: where they overlap it is the bar's.
    assert_equal Color.resolve(:magenta), run.screen.pixel(34, 23)
  end

  def test_a_background_put_up_scrolled_changed_and_handed_another_map
    run = SNES::CheckedRun.new
    run.input_each_frame { |frame| frame == 5 ? [:a] : (frame == 9 ? [:b] : []) }
       .run(program_of do
         screen :tiled
         image :wall, "#" => :gray, "." => rgb(10, 3, 3) do
           "#.######\n" + ("########\n" * 6) + ".######.\n"
         end
         image :water, "~" => :blue, "=" => rgb(12, 12, 31) do
           "~~==~~~~\n" * 8
         end
         tiles :set, "#" => :wall, "~" => :water
         room = background :room, tiles: :set, map: {
           one: "##########\n#~~~~~~~~#\n#~~~##~~~#\n##########\n",
           two: "~~~~~~~~~~\n~########~\n~~~~~~~~~~\n~~~~~~~~~~\n"
         }
         x = 0
         game_loop do
           x += 3
           room.scroll_to x, x / 2
           room.set_tile 2, 1, "#" if pressed(:a)
           room.show_map 1 if pressed(:b)
         end
       end, frames: 14)

    assert_operator run[:x], :>, 0
  end

  # A 64×64 map is 8192 bytes of video RAM, two blanks' worth and more, handed to a background in
  # one pass. It arrives over several blanks with the screen on, and no frame is black: the checked
  # run holds each pass's picture to the interpreter's, and the frames between are read one by one.
  # The view is on the map's last quarter, the last piece copied, so a piece written after its
  # blank ended, and lost, shows as a picture that differs.
  def test_a_big_map_handed_to_a_background_shows_no_black_frame
    program = program_of do
      screen :tiled
      image(:wall, "#" => :gray) { "########\n" * 8 }
      image(:gem, "g" => :green) { "gggggggg\n" * 8 }
      tiles :set, "#" => :wall, "g" => :gem
      room = background :room, tiles: :set, map: { walls: "#{'#' * 64}\n" * 64, gems: "#{'g#' * 32}\n" * 64 }
      game_loop do
        room.scroll_to 260, 280
        room.show_map 1 if pressed(:a)
      end
    end
    press = ->(frame) { frame == 3 ? [:a] : [] }
    SNES::CheckedRun.new.input_each_frame(&press).run(program, frames: 8)
    run = SNES::HeadlessRun.new(watch_picture: true).input_each_frame(&press).run(program, frames: 8)

    assert_operator (1..8).map { |pass| run.frames_took(pass) }.max, :>, 1, "the map takes more than one blank"
    assert_empty run.black_frames
  end

  # Two hundred changed cells, sent in the blank in several pieces with the screen on.
  def test_many_cells_changed_in_one_pass_show_no_black_frame
    program = program_of do
      screen :tiled
      image(:wall, "#" => :gray) { "########\n" * 8 }
      image(:gem, "g" => :green) { "gggggggg\n" * 8 }
      tiles :set, "#" => :wall, "g" => :gem
      room = background :room, tiles: :set, map: "#{'#' * 32}\n" * 32
      i = 0
      game_loop do
        if pressed(:a)
          i = 0
          repeat(200) do
            room.set_tile i % 25, i / 25, "g"
            i += 1
          end
        end
      end
    end
    press = ->(frame) { frame == 3 ? [:a] : [] }
    SNES::CheckedRun.new.input_each_frame(&press).run(program, frames: 8)
    run = SNES::HeadlessRun.new(watch_picture: true).input_each_frame(&press).run(program, frames: 8)

    assert_empty run.black_frames
  end

  # Cells go before their colours, and a fade of the same pass waits for the last of them: a frame
  # showing the new colours over a cell still to change is a picture no pass made. Two hundred cells
  # go in several pieces, each after a look at the line, any of which can find the blank too short.
  def test_cells_changed_with_a_fade_show_no_new_colours_over_old_cells
    program = program_of do
      screen :tiled
      image(:wall, "#" => :gray) { "########\n" * 8 }
      image(:gem, "g" => :green) { "gggggggg\n" * 8 }
      tiles :set, "#" => :wall, "g" => :gem
      room = background :room, tiles: :set, map: "#{'#' * 32}\n" * 32
      i = 0
      game_loop do
        if pressed(:a)
          i = 0
          repeat(200) do
            room.set_tile i % 25, i / 25, "g"
            i += 1
          end
          fade :black, 50
        end
      end
    end
    press = ->(frame) { frame == 3 ? [:a] : [] }
    pictures = []
    width = 256
    run = SNES::HeadlessRun.new(watch_picture: true).input_each_frame(&press).each_frame_drawn do |colors|
      pictures << [colors[(4 * width) + 248], colors[(((7 * 8) + 4) * width) + (24 * 8) + 4]]
    end
    run.run(program, frames: 8)
    wall = pictures.find { |shown, _| shown.positive? }.first

    assert(pictures.any? { |shown, _| shown != wall && shown.positive? }, "the fade shows")
    assert_empty pictures.select { |shown, last_cell| shown != wall && shown.positive? && last_cell == shown }
  end

  # A full queue of cells behind a map handed over in the same pass, which goes first and leaves the
  # blank nearly spent, so the cells' pieces find it too short and wait for the next. The map is a
  # few rows shorter or longer in each game, so in some of them the blank ends part way through the
  # cells. The last 64 cells write walls back over gems the first ones wrote, so a piece sent twice,
  # or out of its order, shows a gem where the interpreter has a wall; a piece lost, or written after
  # its blank ended, shows a wall where it has a gem.
  def test_a_full_queue_of_cells_behind_a_map_lands_once_in_order
    (33..38).each do |rows|
      program = cells_behind_map(rows)
      press = ->(frame) { frame == 3 ? [:a] : [] }
      SNES::CheckedRun.new.input_each_frame(&press).run(program, frames: 8)
      run = SNES::HeadlessRun.new(watch_picture: true).input_each_frame(&press).run(program, frames: 8)

      assert_empty run.black_frames, "a map of #{rows} rows"
    end
  end

  # A map handed to a background in a pass replaces every cell changed on it in the same pass, as
  # the interpreter has it: a background's show_map is done at the frame's end, after the pass's
  # set_tile steps (IR::Frames::PLACED_AT_BOUNDARY). The cells set after it show as the new map's
  # walls, where the cartridge once showed them as gems.
  def test_cells_set_after_a_map_change_in_the_same_pass_follow_the_interpreter
    [1, 24].each do |count|
      program = program_of do
        screen :tiled
        image(:wall, "#" => :gray) { "########\n" * 8 }
        image(:gem, "g" => :green) { "gggggggg\n" * 8 }
        tiles :set, "#" => :wall, "g" => :gem
        background :far, tiles: :set, map: "#{'#' * 64}\n" * 11
        room = background :room, tiles: :set, map: { gems: "#{'g' * 32}\n" * 11, walls: "#{'#' * 32}\n" * 11 }
        i = 0
        game_loop do
          if pressed(:a)
            room.show_map 1
            i = 0
            repeat(count) do
              room.set_tile i % 24, i / 24, "g"
              i += 1
            end
          end
        end
      end

      SNES::CheckedRun.new.input_each_frame { |frame| frame == 3 ? [:a] : [] }.run(program, frames: 8)
    end
  end

  # A background held above a row goes on the third layer, whose map sits just before the first
  # layer's. Its map change drops its own cells and keeps the cells set on the other two.
  def test_a_map_change_on_the_third_layer_keeps_the_other_layers_cells
    program = program_of do
      screen :tiled
      image(:wall, "#" => :gray) { "########\n" * 8 }
      image(:gem, "g" => :green) { "gggggggg\n" * 8 }
      tiles :set, "#" => :wall, "g" => :gem
      room = background :room, tiles: :set, map: Array.new(32) { "#" * 32 }
      far = background :far, tiles: :set, map: Array.new(32) { "#" * 32 }
      top = background :top, tiles: :set, map: { gems: Array.new(4) { "g" * 32 }, walls: Array.new(4) { "#" * 32 } },
                             above_row: 32
      game_loop do
        if pressed(:a)
          room.set_tile 2, 10, "g"
          far.set_tile 3, 12, "g"
          top.set_tile 1, 1, "#"
          top.show_map 1
        end
      end
    end

    SNES::CheckedRun.new.input_each_frame { |frame| frame == 3 ? [:a] : [] }.run(program, frames: 8)
  end

  # The game: on A, a map 64 cells across and +rows+ down onto the background behind, then a full
  # queue of cells on the one in front.
  private def cells_behind_map(rows)
    program_of do
      screen :tiled
      image(:wall, "#" => :gray) { "########\n" * 8 }
      image(:gem, "g" => :green) { "gggggggg\n" * 8 }
      tiles :set, "#" => :wall, "g" => :gem
      far = background :far, tiles: :set, map: { walls: "#{'#' * 64}\n" * rows, gems: "#{'g#' * 32}\n" * rows }
      room = background :room, tiles: :set, map: "#{'#' * 32}\n" * 32
      i = 0
      game_loop do
        if pressed(:a)
          far.show_map 1
          i = 0
          repeat(VBlank::IR::Backends::SNES::Runtime::Picture::MOST_CELLS - 64) do
            room.set_tile i % 24, i / 24, "g"
            i += 1
          end
          i = 0
          repeat(64) do
            room.set_tile i % 24, i / 24, "#"
            i += 1
          end
        end
      end
    end
  end

  # A status bar shows from its top row to the bottom of the screen, over a field that scrolls under
  # it and is hidden there: the bar's see-through pixels, and its rows past its two, show the
  # backdrop. A sprite goes over it. The bar is moved each pass, to rows either side of 127 (the
  # most one step of the console's line table counts), to the top, past the bottom and above it,
  # and a cell of it changes.
  def test_a_status_bar_hides_the_field_under_it_wherever_it_is_put
    run = checked_compiled("SNESBAR", frames: 14) do
      screen :tiled
      image(:dark, "#" => :blue) { "########\n" * 8 }
      image(:star, "#" => :yellow, "." => :blue) { "........\n...#....\n..###...\n...#....\n" + ("........\n" * 4) }
      image(:edge, "#" => :gray) { "########\n" * 8 }
      image(:pip, "#" => :green, "." => :transparent) { "..##....\n" * 8 }
      image(:ball, "#" => :white) { "####\n" * 4 }
      tiles :field_tiles, "." => :dark, "*" => :star
      tiles :bar_tiles, "[" => :edge, "o" => :pip
      field = background :field, tiles: :field_tiles, map: Array.new(32) { |row| (0...32).map { |col| (row + col) % 5 == 0 ? "*" : "." }.join }
      bar = status_bar :score, tiles: :bar_tiles, map: ["[oooo[", "[[[[[["], top: 200
      ball = sprite :ball, at: [20, 190]
      tops = table :tops, [200, 0, 127, 128, 150, 224, 300, -5, 60, 126, 223]
      t = 0
      game_loop do
        field.scroll_by 1, -1
        ball.move_to 20 + (t * 3), 190
        bar.move_to tops[t % 11]
        bar.set_tile 2, 0, "[" if t == 4
        t += 1
      end
    end

    assert_equal 14, run[:t]
  end

  # A scene with a bar beside its field, then one with no bar and two backgrounds: the bar's lines
  # stop, and the second scene's front background shows on every row, the bar's old rows among them.
  # The bar's cell changes every pass, as a clock's digit does.
  def test_a_bar_a_scene_puts_up_leaves_with_the_scene
    program = program_of do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :field_tiles, "r" => :red_art, "b" => :blue_art
      tiles :bar_tiles, "g" => :green_art, "b" => :blue_art
      state = 0
      tick = 0
      scene(:play) do
        background :field, tiles: :field_tiles, map: Array.new(32) { "r" * 32 }
        bar = status_bar :clock, tiles: :bar_tiles, map: ["g" * 32, "g" * 32], top: 208
        bar.set_tile tick % 8, 0, "b"
      end
      scene(:title) do
        background :sky, tiles: :field_tiles, map: Array.new(32) { "r" * 32 }
        background :logo, tiles: :field_tiles, map: Array.new(32) { "b" * 32 }
      end
      game_loop do
        tick += 1
        state = 1 if tick == 8
        call({ 0 => :play, 1 => :title }, number: :state)
      end
    end
    blue = VBlank::Graphics::Color.resolve(:blue)

    run = SNES::CheckedRun.new.run(program, frames: 14)

    assert_equal blue, run.screen.pixel(8, 212), "the front background, where the bar was"
    assert_equal blue, run.screen.pixel(8, 8)
  end

  # Backgrounds in layers are stacked as the layers say, not as they were declared: the near one is
  # declared first and still drawn in front, its see-through cells showing the far one behind, both
  # scrolling at their own speeds, and a sprite that names no layer in front of both.
  def test_backgrounds_in_layers_are_stacked_as_the_layers_say
    run = checked(frames: 10) do
      screen :tiled
      image(:sky, "#" => :blue) { "########\n" * 8 }
      image(:cloud, "#" => :white, "." => :blue) { "..####..\n" * 8 }
      image(:grass, "#" => :green) { "########\n" * 8 }
      image(:tree, "." => :transparent, "L" => :yellow) { "..LLLL..\n" * 8 }
      image(:ball, "#" => :red) { "####\n" * 4 }
      tiles :heavens, "." => :sky, "c" => :cloud
      tiles :scenery, "g" => :grass, "T" => :tree
      layers :distance, :foreground
      near = layer(:foreground) do
        background :ground, tiles: :scenery,
                            map: Array.new(32) { |row| row > 20 ? "g" * 32 : (row == 20 ? ("T  " * 11)[0, 32] : " " * 32) }
      end
      far = layer(:distance) do
        background :sky, tiles: :heavens, map: Array.new(32) { |row| (0...32).map { |col| (row + col) % 7 == 0 ? "c" : "." }.join }
      end
      ball = sprite :ball, at: [40, 150]
      t = 0
      game_loop do
        far.scroll_by 1, 0
        near.scroll_by 2, 0
        ball.move_to 40 + t, 155
        t += 1
      end
    end

    assert_equal 10, run[:t]
  end

  # Sprites in layers, between the backgrounds: a walker in front of the floor and behind a fence
  # of bars with gaps, a bird in front of everything, and a mole behind both backgrounds, seen
  # only through a hole in the floor where the fence has a gap too. Each crosses the others.
  def test_sprites_in_layers_go_behind_the_backgrounds_in_front_of_them
    run = checked(frames: 12) do
      screen :tiled
      image(:dirt, "#" => :gray, "." => :transparent) { "########\n" * 8 }
      image(:hole, "#" => :gray, "." => :transparent) { "##....##\n" * 8 }
      image(:bars, "#" => :blue, "." => :transparent) { "##..##..\n" * 8 }
      image(:walker, "#" => :red) { "########\n" * 8 }
      image(:bird, "#" => :yellow) { "####\n" * 4 }
      image(:mole, "#" => :green) { "########\n" * 8 }
      tiles :ground, "#" => :dirt, "o" => :hole
      tiles :fencing, "|" => :bars
      layers :under, :floor, :walkers, :fence, :sky
      mole = layer(:under) { sprite :mole, at: [20, 40] }
      layer(:floor) { background :floor, tiles: :ground, map: Array.new(32) { |row| row == 5 ? "#####o" + ("#" * 26) : "#" * 32 } }
      walker = layer(:walkers) { sprite :walker, at: [10, 40] }
      layer(:fence) { background :fence, tiles: :fencing, map: Array.new(32) { "|" * 32 } }
      bird = layer(:sky) { sprite :bird, at: [60, 42] }
      t = 0
      game_loop do
        walker.move_to 10 + (t * 3), 40
        bird.move_to 60 - (t * 3), 42
        mole.move_to 36 + t, 38 + t
        t += 1
      end
    end

    assert_equal 12, run[:t]
  end

  # A background held above a row beside two others shows alone there, so the colour math would mix
  # it with the sub screen, where the interpreter mixes it with nothing: one in a see-through layer is
  # not made yet.
  def test_a_held_background_in_a_see_through_layer_is_refused_in_plain_words
    error = assert_raises(SNES::Lowering::NotMadeYet) do
      SNES.new.build(program_of do
        screen :tiled
        image(:wall, "#" => :gray) { "########\n" * 8 }
        tiles :set, "#" => :wall
        full = Array.new(32) { "#" * 32 }
        layers :back, :middle, :glass
        layer(:back) { background :floor, tiles: :set, map: full }
        layer(:middle) { background :rug, tiles: :set, map: full }
        layer(:glass, transparency: 50) do
          background :score, tiles: :set, map: ["#" * 32] * 4, above_row: 32, alone: :without_sprites
        end
        game_loop { wait_vblank }
      end)
    end

    assert_match(/held above a row beside two other backgrounds in a see-through layer/, error.message)
  end

  # A scene's own background goes on the front layer, so one the layers put behind a background
  # every screen shows is not made yet.
  def test_a_scenes_background_behind_one_every_screen_shows_is_refused_in_plain_words
    error = assert_raises(SNES::Lowering::NotMadeYet) do
      SNES.new.build(program_of do
        screen :tiled
        image(:wall, "#" => :gray) { "########\n" * 8 }
        tiles :set, "#" => :wall
        layers :back, :front
        layer(:front) { background :frame, tiles: :set, map: ["##"] }
        state = 0
        scene(:play) { layer(:back) { background :room, tiles: :set, map: ["##"] } }
        game_loop do
          state = 0 if pressed(:a) # a write, so that state is a number the game keeps
          call({ 0 => :play }, number: :state)
        end
      end)
    end

    assert_match(/behind a background that every screen shows/, error.message)
  end

  # The console has one colour math, so two see-through layers on one screen are refused, in a game
  # with no scenes too, where nothing else asks.
  def test_two_see_through_layers_on_one_screen_are_refused_in_plain_words
    error = assert_raises(SNES::LoweringError) do
      SNES.new.build(program_of do
        screen :tiled
        image(:sand, "#" => :gray) { "########\n" * 8 }
        tiles :sands, "#" => :sand
        layers :back, :words, :light
        layer(:back) { background :floor, tiles: :sands, map: Array.new(32) { "#" * 32 } }
        layer(:words, shows: 100, shows_behind: 100) { sprite :sand, at: [8, 8] }
        layer(:light, shows: 100, shows_behind: 100, subtract: true) { background :lamp, tiles: :sands, map: ["#"] }
        game_loop { wait_vblank }
      end)
    end

    assert_match(/:words and :light are see-through on one screen/, error.message)
  end

  # A background bent row by row: each of the screen's rows shown at its own sideways offset, worked
  # out by the game at every frame boundary for the frame after, on top of the layer's own scroll.
  # The block counts its rows too, which the checked run holds to the interpreter's count: 224 at
  # each boundary. The other layer stays flat.
  def test_a_background_bent_row_by_row_shows_each_row_where_the_interpreter_does
    run = checked(frames: 8) do
      screen :tiled
      image(:water, "~" => :blue, "|" => :white) { "~~|~~~~~\n~~~~~~|~\n" * 4 }
      image(:sky, "#" => :cyan, "o" => :yellow) { "##o#####\n" * 8 }
      tiles :below, "~" => :water
      tiles :above, "#" => :sky
      sky = background :sky, tiles: :above, map: Array.new(32) { "#" * 32 }
      water = background :water, tiles: :below, map: Array.new(32) { |row| row < 10 ? " " * 32 : "~" * 32 }
      ripple = table :ripple, (0...16).map { |i| (Math.sin(i * 2 * Math::PI / 16) * 5).round }
      phase = 0
      rows = 0
      water.scroll_each_row do |row|
        rows += 1
        ripple[(row - phase) % 16]
      end
      game_loop do
        phase += 1
        water.scroll_by 3, 0
        sky.scroll_by 1, 0
      end
    end

    assert_equal 224 * 9, run[:rows], "eight passes, and the wait before the first of them"
  end

  # The bend is worked out for all 224 rows at every boundary, so what each row costs is paid 224
  # times a pass. A ripple read from a table at the row less the phase, wrapped to sixteen, fits two
  # frames.
  def test_a_rippling_bend_keeps_up_with_the_screen
    program = program_of do
      screen :tiled
      image(:water, "~" => :blue, "|" => :white) { "~~|~~~~~\n~~~~~~|~\n" * 4 }
      tiles :below, "~" => :water
      water = background :water, tiles: :below, map: Array.new(32) { "~" * 32 }
      ripple = table :ripple, (0...16).map { |i| (Math.sin(i * 2 * Math::PI / 16) * 5).round }
      phase = 0
      water.scroll_each_row { |row| ripple[(row - phase) % 16] }
      game_loop { phase += 1 }
    end
    run = SNES::HeadlessRun.new.run(program, frames: 6)

    assert_operator (2..6).map { |pass| run.frames_took(pass) }.max, :<=, 2
  end

  # A title arriving in two halves: a dear block, a table read and a divide on each side, picked
  # by one line. Row by row that is more than a frame's work; a band at a time it is a pass a frame.
  private def two_halves_game
    program_of do
      screen :tiled
      image(:bars, "." => :blue, "#" => :white) { "##......\n" * 8 }
      tiles :set, "#" => :bars
      logo = background :logo, tiles: :set, map: Array.new(32) { "#" * 32 }
      steps = table :steps, (0...64).map { |i| i * 3 }
      at = 0
      logo.scroll_each_row { |row| row >= 68 ? steps[at & 63] / 3 : 0 - (steps[at & 63] / 3) }
      game_loop do
        at += 1
        logo.scroll_by 1, 0
      end
    end
  end

  def test_a_bend_split_at_a_line_costs_a_pass_a_frame
    run = SNES::HeadlessRun.new.run(two_halves_game, frames: 12)

    assert_equal [1], (2..12).map { |pass| run.frames_took(pass) }.uniq
  end

  def test_a_bend_split_at_a_line_shows_each_half_where_the_interpreter_does
    SNES::CheckedRun.new.run(two_halves_game, frames: 12)
  end

  # A square of 16×16 takes one row of the console's table of 128, so a hundred of them show. As
  # 8×8 pieces they would be four hundred, and the last would not be drawn.
  def test_a_hundred_big_sprites_all_show
    checked(frames: 3) do
      screen :tiled
      image(:ball, "#" => :red, "o" => :yellow, "." => :blue) { (["##oo....##oo...."] * 16).join("\n") }
      10.times { |row| 10.times { |column| sprite :ball, at: [column * 20, row * 20] } }
      game_loop { }
    end
  end

  # A picture wider and taller than 16 is squares of 16 and 8×8 pieces round them, each in its own
  # place, and half a square left blank is still the square.
  def test_a_big_picture_shows_its_squares_and_its_edges
    checked(frames: 3) do
      screen :tiled
      rows = Array.new(8) { "rrrrrrrrggggggggbbbbbbbb" } + Array.new(8) { "........yyyyyyyywwwwwwww" } +
             Array.new(8) { "mmmmmmmm........cccccccc" }
      image(:patch, "r" => :red, "g" => :green, "b" => :blue, "y" => :yellow, "w" => :white,
                    "m" => :magenta, "c" => :cyan, "." => :transparent) { rows.join("\n") }
      sprite :patch, at: [40, 40]
      game_loop { }
    end
  end

  # A hundred squares all different: their tiles run past the console's first page of 256, where a
  # square's lower half would come round to the top of the page if it were laid out across it.
  def test_squares_past_the_first_page_of_tiles_show_their_own_lower_halves
    checked(frames: 3) do
      screen :tiled
      100.times do |number|
        rows = Array.new(16) { |row| (0...16).map { |column| number[(row + column) % 7] == 1 ? "#" : "o" }.join }
        rows[0] = format("%016b", number).tr("01", "o#")
        image(:"ball_#{number}", "#" => :red, "o" => :yellow) { rows.join("\n") }
        sprite :"ball_#{number}", at: [(number % 10) * 20, (number / 10) * 20]
      end
      game_loop { }
    end
  end

  # Two hundred squares made of four 8×8 tiles fit as 8×8 pieces and not as squares, so the game
  # is built that way rather than refused.
  def test_squares_that_only_fit_as_small_pieces_still_build
    program = program_of do
      screen :tiled
      inks = %w[r g b w]
      names = Array.new(200) do |number|
        corners = [number % 4, (number / 4) % 4, (number / 16) % 4, number / 64].map { |ink| inks[ink] * 8 }
        rows = Array.new(8) { corners[0] + corners[1] } + Array.new(8) { corners[2] + corners[3] }
        image(:"ball_#{number}", "r" => :red, "g" => :green, "b" => :blue, "w" => :white) { rows.join("\n") }
        :"ball_#{number}"
      end
      flipper = sprite :flipper, frames: names, rate: 1, at: [40, 40]
      game_loop { flipper }
    end
    tight = SNES::Art.new
    pictures = program.walk.select { |node| node.kind == :bitmap }.map { |node| VBlank::IR::Assets::Image.of(node) }
    assert_raises(SNES::Art::TooMuch) { pictures.each_with_index { |image, name| tight.sprite_picture(name, image) } }

    SNES::CheckedRun.new.run(program, frames: 6)
  end

  # The rows of the table a picture of pieces takes, in a game of +pieces+.
  private def rows_of_pieces(pieces)
    program = program_of do
      screen :tiled
      image :word, colors: %i[transparent red blue], pieces: pieces
      sprite :word, at: [40, 40]
      game_loop { }
    end
    image = VBlank::IR::Assets::Image.of(program.walk.find { |node| node.kind == :bitmap })
    SNES::Art.new.sprite_picture(:word, image).pieces
  end

  # Letters of 16×16 twelve pixels apart, overlapping, off every grid, as a cartridge keeps its
  # menu: one row each, and four tiles each, where cutting the picture would take many of both.
  def test_a_big_piece_takes_one_row_however_it_sits
    letter = Array.new(256) { |i| i.odd? ? 1 : 2 }
    pieces = rows_of_pieces(Array.new(10) { |n| [(n * 12) + 1, 5, letter] })

    assert_equal 10, pieces.length
    assert(pieces.all?(&:big))
    assert_equal 1, pieces.map(&:tile).uniq.length, "ten letters alike share their tiles"
  end

  # A small piece alike to a quarter of a big one is drawn from that quarter's tile.
  def test_a_small_piece_shares_a_tile_with_a_big_piece
    quarter = Array.new(64) { |i| (i % 3) + 1 > 2 ? 2 : 1 }
    big = Array.new(256) { |i| i % 16 < 8 && i < 128 ? quarter[((i / 16) * 8) + (i % 16)] : 2 }
    pieces = rows_of_pieces([[0, 0, big], [20, 0, quarter]])

    assert_equal pieces.first.tile, pieces.last.tile
  end

  # What a build of +block+ for the Super Nintendo prints.
  private def said_by_build(&block)
    err = StringIO.new
    VBlank.build("WORDS", console: :snes, out: StringIO.new, err: err, &block)
    err.string
  end

  # Three sprites of fifty pieces each: every picture fits, and one screen needs 150 rows of 128.
  def test_a_build_says_when_a_screen_passes_the_sprite_table
    said = said_by_build do
      # Its row holds too many pieces too, which would stop the build.
      screen :tiled, allow_crowded_rows: true
      image :wide, colors: %i[transparent red], pieces: Array.new(50) { |n| [n, 0, Array.new(64, 1)] }
      3.times { |n| sprite :wide, at: [n * 20, 40] }
      game_loop { }
    end

    assert_match(/150 rows of the sprite table/, said)
    assert_match(/:wide \(50 rows\) 3 times/, said, "it names the sprites it counted")
  end

  def test_a_build_that_fits_the_sprite_table_says_nothing_of_it
    said = said_by_build do
      # Its row holds too many pieces too, which would stop the build.
      screen :tiled, allow_crowded_rows: true
      image :wide, colors: %i[transparent red], pieces: Array.new(50) { |n| [n, 0, Array.new(64, 1)] }
      sprite :wide, at: [20, 40]
      game_loop { }
    end

    refute_match(/sprite table/, said)
  end

  # A title of 100 pieces and a play screen of two players of 20 each, which a variable picks
  # one at a time, the players drawn in an order the game works out or not: 140 rows declared,
  # never more than 100 up together.
  private def two_screens_game(ordered:, player_pieces: 20)
    proc do
      # Players of more than 20 pieces pass the table on purpose, and a build stops on that
      # unless the game asks for it.
      screen :tiled, allow_crowded_rows: player_pieces > 20
      image :banner, colors: %i[transparent red], pieces: Array.new(50) { |n| [n, 0, Array.new(64, 1)] }
      image :player, colors: %i[transparent green], pieces: Array.new(player_pieces) { |n| [n, 0, Array.new(64, 1)] }
      t = 0
      where = 0
      scene :title do
        2.times { |n| sprite :banner, at: [10, 20 + (n * 20)] }
      end
      scene :play do
        players = Array.new(2) { |n| sprite :player, at: [10, 100 + (n * 20)] }
        draw_in_order(*players) { |player| player.y } if ordered
      end
      game_loop do
        t += 1
        where = 1 if t == 10
        call({ 0 => :title, 1 => :play }, number: :where)
      end
    end
  end

  # How many rows of the sprite table the cartridge built from +block+ shows after each of
  # +frames+ frames, read in bsnes.
  private def rows_shown_each_frame(frames, &block)
    rom = VBlank.build("ROWS", console: :snes, out: StringIO.new, err: StringIO.new, &block)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "rows.sfc")
      rom.write(path)
      core = VBlank::Diagnostics::Emulator.open_snes(path, save_dir: dir)
      shown = Array.new(frames) do
        core.run_frame
        (0...128).count { |row| core.oam.getbyte((row * 4) + 1) < 224 }
      end
      core.destroy
      shown
    end
  end

  # The cartridge hands out rows as it places the sprites that show, so the title's 100 and play's
  # 40 take turns at the same rows, ordered or not. The first frames are the console starting,
  # before the game's first pass has placed a sprite.
  def test_screens_never_up_together_take_turns_at_the_sprite_table
    [false, true].each do |ordered|
      shown = rows_shown_each_frame(20, &two_screens_game(ordered: ordered))

      assert_equal [100, 40], shown.last(14).uniq, "ordered: #{ordered}"
    end
  end

  def test_sprite_table_count_adds_no_ordered_sprite_off_its_screen
    [false, true].each do |ordered|
      refute_match(/sprite table/, said_by_build(&two_screens_game(ordered: ordered)), "ordered: #{ordered}")
    end
  end

  # Players of 70 pieces: the play screen can take 140 rows, and says so the same, ordered or not.
  def test_sprite_table_warning_names_the_scene_ordered_or_not
    said = [false, true].map { |ordered| said_by_build(&two_screens_game(ordered: ordered, player_pieces: 70)) }

    assert_equal said.first, said.last
    assert_match(/scene :play can take 140 rows of the sprite table/, said.first)
    assert_match(/:player \(70 rows\) 2 times/, said.first)
  end

  # The game of the test above that only fits as small pieces, and now says that it did.
  def test_a_build_says_when_it_gives_up_squares
    said = said_by_build do
      screen :tiled
      inks = %w[r g b w]
      names = Array.new(200) do |number|
        corners = [number % 4, (number / 4) % 4, (number / 16) % 4, number / 64].map { |ink| inks[ink] * 8 }
        rows = Array.new(8) { corners[0] + corners[1] } + Array.new(8) { corners[2] + corners[3] }
        image(:"ball_#{number}", "r" => :red, "g" => :green, "b" => :blue, "w" => :white) { rows.join("\n") }
        :"ball_#{number}"
      end
      flipper = sprite :flipper, frames: names, rate: 1, at: [40, 40]
      game_loop { flipper }
    end

    assert_match(/built from pieces of 8×8/, said)
  end

  # A piece that draws nothing takes no row.
  def test_a_piece_that_draws_nothing_takes_no_row
    assert_equal 1, rows_of_pieces([[0, 0, Array.new(64, 0)], [8, 0, Array.new(64, 1)]]).length
  end

  # The game as played: letters of 16×16 over a small piece, a row each, on the console.
  def test_big_pieces_off_the_grid_show_as_the_interpreter_shows_them
    letter = Array.new(256) { |i| (i / 16) % 16 < 3 || i % 16 < 3 ? 1 : 2 }
    checked(frames: 3) do
      screen :tiled
      image :word, colors: %i[transparent red blue],
                   pieces: [[3, 2, Array.new(64, 2)], *Array.new(5) { |n| [(n * 13) + 1, 5, letter] }]
      sprite :word, at: [40, 40]
      game_loop { }
    end
  end

  # A big square that hangs off each edge shows the part on the screen, and nothing comes round
  # to the other side.
  def test_big_sprites_hanging_off_every_edge_show_their_parts
    checked(frames: 3) do
      screen :tiled
      image(:ball, "#" => :red, "o" => :yellow) { (["##oo##oo##oo##oo"] * 16).join("\n") }
      sprite :ball, at: [-12, 40]
      sprite :ball, at: [248, 40]
      sprite :ball, at: [60, -12]
      sprite :ball, at: [100, 216]
      sprite :ball, at: [-15, -15]
      game_loop { }
    end
  end

  # Each way of comparing the row turns on a row of its own, and a band that started one row out
  # would show here as one row of bars in the wrong place.
  def test_a_band_starts_on_the_row_each_comparison_turns_on
    checked(frames: 3) do
      screen :tiled
      image(:bars, "." => :blue, "#" => :white) { "##......\n" * 8 }
      tiles :set, "#" => :bars
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      field.scroll_each_row { |row| row <= 9 ? 0 : row > 20 ? 1 : row == 15 ? 2 : row != 16 ? 3 : 4 }
      game_loop { }
    end
  end

  # The number a bend's block reads, kept in an object the game hands its scenes.
  class BendPhase
    attr_accessor :n

    def initialize = @n = 0
  end

  # A scene that bends its background: `scroll_each_row` in `initialize` belongs to this scene.
  class BentAwayScene < VBlank::Scene
    def initialize(map, ripple, phase)
      super()
      background(:one, tiles: :set, map: map).scroll_each_row do |row|
        ripple[(((row * row) / 7) + ((row * 5) / 3) + (row % 7) - phase.n) % 16] +
          ((row * row * 3) / (phase.n + 3)) + (row % 5)
      end
    end

    def update; end
  end

  class PlainAwayScene < VBlank::Scene
    def initialize(map)
      super()
      background :two, tiles: :set, map: map
    end

    def update; end
  end

  # All 224 rows of a block reading a table can take more than a frame, so a scene that does not
  # show it must not pay for them. The game keeps up on the other screen.
  def test_a_bend_takes_no_frame_while_its_scene_is_away
    program = program_of do
      screen :tiled
      image(:bars, "." => :blue, "#" => :white) { "##......\n" * 8 }
      tiles :set, "#" => :bars
      map = Array.new(32) { "#" * 32 }
      ripple = (0...16).map { |i| i * 2 }
      phase = BendPhase.new
      bent = scene BentAwayScene, map, ripple, phase
      plain = scene PlainAwayScene, map
      room = 1
      shown = 0
      game_loop do
        phase.n += 1
        shown = frames_since_power_on
        room = 0 if phase.n > 1000
        room.zero? ? bent.update : plain.update
      end
    end
    run = SNES::HeadlessRun.new.run(program, frames: 20)

    assert_operator run[:shown], :<, 30, "twenty passes, and a few frames of setting up"
  end

  # Tiles painted from a list: each byte two pixels, the left one in the low four bits, each four
  # bits a place in the run's colours. The bytes are written so every place shows at every pixel of
  # a row over the passes, and the copy is owed, so it arrives in the gap after the pass that said
  # `changed`. A second run's list holds fewer bytes than its tiles, so the rest is see-through; it
  # shrinks now and then too, leaving bytes past its end that must not show.
  def test_tiles_painted_from_a_list_show_what_the_list_holds
    run = checked(frames: 10) do
      screen :tiled
      colors = [:transparent, :red, :green, :blue, :yellow, :white, :cyan, :magenta, :gray,
                rgb(31, 16, 0), rgb(16, 0, 31), rgb(0, 16, 16), rgb(20, 20, 4), rgb(4, 20, 20), rgb(28, 8, 8),
                rgb(8, 28, 8)]
      pixels = list :pixels, capacity: 64, width: :byte
      short = list :short, capacity: 32, width: :byte
      image(:floor, "#" => :black) { "########\n" * 8 }
      painted = tiles :painted, from: pixels, count: 2, colors: colors, "#" => :floor
      partial = tiles :partial, from: short, count: 1, colors: %i[transparent orange white]
      background :under, tiles: :painted, map: [[1, 2, "#"], ["#", "#", "#"]]
      background :over, tiles: :partial, map: [[nil, nil, nil], [1, nil, nil]]
      64.times { pixels.push 0 }
      t = 0
      i = 0
      game_loop do
        i = 0
        repeat(64) do
          pixels[i] = (i * 17) + (t * 33)
          i += 1
        end
        painted.changed
        short.push ((t % 2) + 1) + 32 if t < 20 # places 1 or 2, then 2: never see-through
        short.pop if t % 3 == 2
        partial.changed
        t += 1
      end
    end

    assert_equal 10, run[:t]
  end

  # A sprite's picture painted from a list (a canvas a sprite shows), and a canvas shown at once
  # (`changed now: true`), whose pixels are in the pass that drew them.
  def test_a_sprites_picture_and_a_canvas_changed_now_show_what_was_painted
    run = checked(frames: 8) do
      screen :tiled
      tag = canvas :tag, width: 16, height: 16, colors: %i[transparent white green], as: :sprite
      board = canvas :board, width: 32, height: 8, colors: %i[transparent yellow]
      background :board_bg, tiles: :board, map: board.cells
      mark = sprite :tag, at: [40, 40]
      t = 0
      game_loop do
        tag.pixel (t * 5) % 16, (t * 3) % 16, :green
        board.fill_rect t * 3, 2, 3, 3, :yellow
        board.changed now: true
        mark.move_to 40 + t, 40
        t += 1
      end
    end

    assert_equal 8, run[:t]
  end

  # A canvas a sprite shows, with a plain sprite declared before it: each shows its own picture.
  # The canvas's picture is made first, so the pictures' numbers are not the order the sprites
  # name them in, and each sprite's table says the number the picture was made with.
  def test_a_canvas_sprite_after_a_plain_one_shows_its_own_picture
    run = checked(frames: 4) do
      screen :tiled
      image(:ball, "#" => :red) { "########\n" * 8 }
      ball = sprite :ball, at: [10, 10]
      tag = canvas :tag, width: 16, height: 16, colors: %i[transparent white green], as: :sprite
      sprite :tag, at: [40, 40]
      t = 0
      game_loop do
        tag.pixel t, t, :green
        ball.move_to 10 + t, 10
        t += 1
      end
    end

    assert_equal 4, run[:t]
  end

  # A canvas a sprite shows can be any size in whole 8×8 pieces on a Super Nintendo, which cuts
  # every sprite's picture into pieces: hero's sign box, 192×16, typed into a letter at a time.
  def test_a_canvas_sprite_of_any_size_in_whole_pieces_shows_what_was_painted
    run = checked(frames: 6, built_for: :snes) do
      screen :tiled
      box = canvas :box, width: 192, height: 16, colors: %i[transparent white blue], as: :sprite
      sprite :box, at: [24, 144]
      t = 0
      game_loop do
        box.clear :blue if t == 0
        box.fill_rect 4 + (t * 30), 4, 20, 8, :white
        t += 1
      end
    end

    assert_equal 6, run[:t]
  end

  # ...and a side that is not whole pieces is refused, saying what to make it.
  def test_a_canvas_sprite_not_in_whole_pieces_is_refused_in_plain_words
    error = assert_raises(ArgumentError) do
      program_of(built_for: :snes) do
        screen :tiled
        canvas :box, width: 100, height: 16, colors: %i[transparent white], as: :sprite
        game_loop { wait_vblank }
      end
    end

    assert_match(/100x16.*multiple of 8/, error.message)
  end

  # A sprite drawn with other colours (`draw_with`), as pacman flashes when caught: each place of
  # the picture's own list shows the colour at the same place of the list it is drawn with, one
  # of two lists picked by a number the game works out, and its own colours again with `:own`. A
  # second sprite shows the same picture in its own colours throughout, and the reader of the
  # drawn sprites names the picture each shows.
  def test_a_sprite_drawn_with_other_colours_shows_them
    run = checked(frames: 12) do
      screen :tiled
      colors :flash, %i[transparent white blue cyan]
      colors :dim, %i[transparent gray green black]
      face_art = Array.new(256) { |i| %i[yellow red orange][((i % 16) / 4 + (i / 64)) % 3] }
      image :face, width: 16, height: 16, data: face_art, colors: %i[transparent yellow red orange]
      face = sprite :face, at: [20, 20]
      sprite :face, at: [60, 20]
      t = 0
      game_loop do
        if t < 8
          face.draw_with %i[flash dim], showing: (t >> 1) & 1
        else
          face.draw_with :own
        end
        face.move_to 20 + t, 20
        t += 1
      end
    end

    assert_equal 12, run[:t]
    assert_equal %i[face face], run.sprites.map(&:picture)
  end

  # A layer half see-through: colour math adds what is behind it to it and halves the sum, on every
  # pixel where its own is drawn; where its tiles are see-through, what is behind shows plain, and a
  # sprite in front is solid. 55 is half on the interpreter too: what is behind takes its share
  # rounded down to sixteenths, 8. The console halves the channels' sum; the interpreter mixes them
  # widened to eight bits, which is a step higher for some colours (31 and 30 among them, in the
  # white over the gray), so the checked run holds such a game to the interpreter within a step of
  # each channel — and a layer shown whole where it should be halved is far more than a step.
  def test_a_layer_half_see_through_mixes_with_the_background_behind_it
    run = checked(frames: 8) do
      screen :tiled
      image(:ground, "#" => rgb(30, 30, 30), "+" => :blue) { "####++++\n" * 8 }
      image(:mist, "o" => :white, "." => :transparent) { "oooo....\noooooooo\n" * 4 }
      image(:ball, "#" => :red) { "####\n" * 4 }
      tiles :world_tiles, "#" => :ground
      tiles :air_tiles, "o" => :mist
      layers :world, :air
      layer(:world) { background :world, tiles: :world_tiles, map: Array.new(32) { "#" * 32 } }
      air = layer(:air, transparency: 55) do
        background :air, tiles: :air_tiles, map: Array.new(32) { |row| row.even? ? "o" * 32 : "o " * 16 }
      end
      ball = sprite :ball, at: [30, 30]
      t = 0
      game_loop do
        air.scroll_by 1, 1
        ball.move_to 30 + t, 30
        t += 1
      end
    end

    assert_equal 8, run[:t]
  end

  # A layer of sprites half see-through, as lake's jellyfish are: each is mixed with the scenery
  # behind it, never with another sprite — a ghost passing over the hero hides the hero and shows
  # the floor through itself — and its see-through pixels show what is behind plain. The ghosts
  # take the console's last four sprite palettes, the only ones its colour math reaches.
  def test_a_layer_of_sprites_half_see_through_mixes_with_the_scenery_behind_it
    run = checked(frames: 10) do
      screen :tiled
      image(:ground, "#" => rgb(30, 30, 30), "+" => :blue) { "####++++\n" * 8 }
      image(:hero, "#" => :green) { "########\n" * 8 }
      image(:ghost, "o" => :white, "." => :transparent) { "oooo....\noooooooo\n" * 8 }
      tiles :world_tiles, "#" => :ground
      layers :world, :actors, :ghosts
      floor = layer(:world) { background :world, tiles: :world_tiles, map: Array.new(32) { "#" * 32 } }
      layer(:actors) { sprite :hero, at: [40, 40] }
      ghost = layer(:ghosts, transparency: 50) { sprite :ghost, at: [20, 36] }
      t = 0
      game_loop do
        floor.scroll_by 1, 0
        ghost.move_to 20 + (t * 3), 36
        t += 1
      end
    end

    assert_equal 10, run[:t]
  end

  # A sprite the game puts into a see-through layer of sprites is mixed there and solid out of it
  # (the interpreter's Reference#set_see_through_for), which this build does not make yet.
  def test_a_sprite_put_in_and_out_of_a_see_through_layer_is_refused_in_plain_words
    error = assert_raises(SNES::Lowering::NotMadeYet) do
      SNES.new.build(program_of do
        screen :tiled
        image(:ground, "#" => rgb(30, 30, 30)) { "########\n" * 8 }
        image(:hero, "#" => :green) { "########\n" * 8 }
        tiles :world_tiles, "#" => :ground
        layers :world, :actors, :ghosts
        layer(:world) { background :world, tiles: :world_tiles, map: Array.new(32) { "#" * 32 } }
        layer(:ghosts, transparency: 50) { sprite :hero, at: [100, 36] }
        hero = layer(:actors) { sprite :hero, at: [40, 40] }
        game_loop { hero.put_in_layer :ghosts }
      end)
    end

    assert_match(/put in and out of a see-through layer/, error.message)
  end

  # Letters added to what is behind them, as a title brings its menu up: the whole of each, the sum
  # held at the brightest. A sprite in another layer stays solid, and a pixel of nought in a letter
  # shows what is behind it, since adding nothing changes nothing.
  private def glowing_letters(behind)
    program_of do
      screen :tiled
      image(:sky, "#" => rgb(0, 0, 31)) { "########\n" * 8 }
      image(:letter, "o" => rgb(31, 31, 0), "." => :transparent) { "oooo....\n" * 8 }
      image(:hero, "#" => :green) { "########\n" * 8 }
      tiles :world_tiles, "#" => :sky
      layers :world, :actors, :letters
      layer(:world) { background :world, tiles: :world_tiles, map: Array.new(32) { "#" * 32 } }
      layer(:actors) { sprite :hero, at: [40, 40] }
      layer(:letters, shows: 100, shows_behind: behind) { sprite :letter, at: [20, 36] }
      game_loop { }
    end
  end

  def test_a_layer_of_sprites_added_to_the_scenery_behind_it
    run = SNES::CheckedRun.new.run(glowing_letters(100), frames: 6)

    assert_equal 0x7FFF, run.screen.pixel(21, 37), "yellow added to blue"
    assert_equal 0x7C00, run.screen.pixel(26, 37), "the letter's see-through pixels"
    assert_equal VBlank::Graphics::Color.resolve(:green), run.screen.pixel(44, 44), "a sprite in another layer"
  end

  # A title's letters added to the title's own background, as a scene owns them: the picture
  # agrees frame by frame as the title hands over to a map with no see-through layer, whose
  # backgrounds take the same layers and whose colours nothing adds to, and back again.
  def test_a_scene_owns_a_layer_added_to_its_own_background
    run = scene_with_letters(behind: 100, frames: 6)

    assert_equal 0x7FFF, run.screen.pixel(21, 37), "yellow added to the title's blue"
    assert_equal rgb_number(31, 0, 0), scene_with_letters(behind: 100, frames: 14).screen.pixel(21, 37), "the map's red, plain"
    assert_equal 0x7FFF, scene_with_letters(behind: 100, frames: 24).screen.pixel(21, 37), "the title back"
  end

  # The title's letters turned solid stay solid when it comes back: the amount is the game's.
  def test_a_scene_back_keeps_the_amount_its_layer_was_left_at
    run = scene_with_letters(behind: 100, frames: 24, solid_at: 6)

    assert_equal 0x03FF, run.screen.pixel(21, 37), "the letter, solid"
  end

  # A background in the layer a scene sees through is mixed on that scene alone.
  def test_a_scene_owns_a_background_half_see_through
    checked(frames: 20) do
      screen :tiled
      image(:sky, "#" => :blue) { "########\n" * 8 }
      image(:mist, "o" => :red) { "oooooooo\n" * 8 }
      image(:wall, "#" => :green) { "########\n" * 8 }
      tiles :sky_tiles, "#" => :sky
      tiles :mist_tiles, "o" => :mist
      tiles :wall_tiles, "#" => :wall
      layers :world, :air
      full = Array.new(32) { "#" * 32 }
      scene(:misty) do
        layer(:world) { background :world, tiles: :sky_tiles, map: full }
        layer(:air, transparency: 50) { background :air, tiles: :mist_tiles, map: Array.new(4) { "oooo" } }
      end
      scene(:plain) do
        background :far, tiles: :wall_tiles, map: full
        background :near, tiles: :wall_tiles, map: Array.new(4) { "####" }
      end
      state = 0
      t = 0
      game_loop do
        t += 1
        state = 1 if t > 8
        call({ 0 => :misty, 1 => :plain }, number: :state)
      end
    end
  end

  private def rgb_number(red, green, blue) = red | (green << 5) | (blue << 10)

  private def scene_with_letters(behind:, frames:, solid_at: nil)
    checked(frames: frames) do
      screen :tiled
      image(:sky, "#" => rgb(0, 0, 31)) { "########\n" * 8 }
      image(:ground, "#" => rgb(31, 0, 0)) { "########\n" * 8 }
      image(:letter, "o" => 0x03FF, "." => :transparent) { "oooo....\n" * 8 }
      tiles :sky_tiles, "#" => :sky
      tiles :ground_tiles, "#" => :ground
      layers :world, :letters
      full = Array.new(32) { "#" * 32 }
      glow = behind
      scene(:title) do
        layer(:world) { background :world, tiles: :sky_tiles, map: full }
        layer(:letters, shows: 100, shows_behind: glow) { sprite :letter, at: [20, 36] }
      end
      scene(:map) { background :island, tiles: :ground_tiles, map: full }
      state = 0
      t = 0
      game_loop do
        t += 1
        state = 1 if t > 8
        state = 0 if t > 16
        glow = 0 if solid_at && t == solid_at
        call({ 0 => :title, 1 => :map }, number: :state)
      end
    end
  end

  # What a title does on the frame it settles: the letters turn solid in one frame, by a number the
  # game changes from 100 to 0.
  def test_a_layer_added_to_what_is_behind_it_turns_solid_on_a_frame_the_game_picks
    yellow = 0x03FF
    run = checked(frames: 12) do
      screen :tiled
      image(:sky, "#" => rgb(0, 0, 31)) { "########\n" * 8 }
      image(:letter, "o" => yellow, "." => :transparent) { "oooo....\n" * 8 }
      tiles :world_tiles, "#" => :sky
      layers :world, :letters
      layer(:world) { background :world, tiles: :world_tiles, map: Array.new(32) { "#" * 32 } }
      glow = 100
      layer(:letters, shows: 100, shows_behind: glow) { sprite :letter, at: [20, 36] }
      t = 0
      game_loop do
        t += 1
        glow = 0 if t == 6
      end
    end

    assert_equal yellow, run.screen.pixel(21, 37), "solid at the end"
  end

  # The console mixes a layer with what is behind it only by half: other amounts, and amounts the
  # game works out as it runs, are refused in plain words, and so is a see-through layer with
  # nothing that covers the whole screen behind it, where the console would show it whole.
  def test_amounts_the_console_cannot_mix_are_refused_in_plain_words
    {
      "a different amount" => [40, true, /half see-through.*50 to 56/m],
      "an amount worked out as the game runs" => [:game, true, /as the game runs/],
      "nothing covering the screen behind" => [55, false, /covers the whole screen/]
    }.each do |what, (amount, covered, words)|
      error = assert_raises(SNES::LoweringError, what) { SNES.new.build(see_through_game(amount, covered)) }
      assert_match words, error.message, what
    end
  end

  private def see_through_game(amount, covered)
    program_of do
      screen :tiled
      image(:ground, "#" => :gray, "." => :transparent) { covered ? "########\n" * 8 : "####....\n" * 8 }
      image(:mist, "o" => :white) { "oooooooo\n" * 8 }
      tiles :world_tiles, "#" => :ground
      tiles :air_tiles, "o" => :mist
      layers :world, :air
      layer(:world) { background :world, tiles: :world_tiles, map: Array.new(32) { "#" * 32 } }
      # `var`: the amount must be one the game works out as it runs, which a plain number nothing
      # writes is not.
      mist = var :mist, 0
      transparency = amount == :game ? 100 - mist : amount
      layer(:air, transparency: transparency) { background :air, tiles: :air_tiles, map: ["oo"] }
      game_loop { mist += 1 }
    end
  end

  # +built_for+ builds the program as a Super Nintendo game from the start, for what the builder
  # allows on that console alone; otherwise it is built as the Advance's and then named the SNES's.
  private def program_of(built_for: nil, &game)
    console = built_for || :gba
    program = VBlank.game("PICTURE", consoles: [console], &game).program(console: console)
    program.copy.tap { |built| built.console = :snes }
  end

  # The same, with the game built on the compiler as a game file is: a game whose bar moves.
  private def checked_compiled(name, frames:, &game)
    program = VBlank.game(name, consoles: %i[gba], &game).program(console: :gba)
    SNES::CheckedRun.new.run(program.copy.tap { |built| built.console = :snes }, frames: frames)
  end

  private def checked(frames: nil, built_for: nil, &game)
    SNES::CheckedRun.new.run(program_of(built_for: built_for, &game), frames: frames)
  end
end
