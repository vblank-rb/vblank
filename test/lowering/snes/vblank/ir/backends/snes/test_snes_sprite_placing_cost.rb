# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a Super Nintendo build spends each pass putting its sprites into the console's sprite table,
# in master clocks of the frame's 357,368, read off the console.
#
# The measure is a console game's own routine for the same job: Super Metroid's "add spritemap to
# OAM" ($81:879F, patrickjohnston.org/bank/81), about thirty instructions and 750 clocks for each
# piece it puts in the table, counted from the listing's instruction cycles.
#
# These are for the Super Nintendo's run (rake test:lowering:snes): on any other the games the
# interpreter is compared with here are played by the interpreter alone.
class TestSNESSpritePlacingCost < Minitest::Test
  SPRITES = 64
  HIDDEN_Y = VBlank::IR::Backends::SNES::Runtime::Picture::HIDDEN_Y

  # Sprites of one 8×8 piece each, standing still.
  def self.dots(count)
    VBlank.game("DOTS", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      count.times { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      game_loop { }
    end
  end

  # The same dots, all a pixel to and fro together every +every+ passes from the pass after
  # +start+ until the pass +stop+, or for good, and once more, a pixel on, on the pass +nudge+.
  # From the pass +quicken+ they step on every pass.
  # With +square+, one sprite of a 16×16 square stands among them, so the game's pieces come in
  # two sizes, nearly all of them small.
  def self.moving_dots(count, every: 1, start: 0, stop: 1 << 30, nudge: 0, quicken: 1 << 30, square: false)
    VBlank.game("MOVING", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      if square
        image(:big, "r" => :red) { (["r" * 16] * 16).join("\n") }
        sprite :square, image: :big, at: [120, 120]
      end
      dots = Array.new(count) { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      t = 0
      held = 0
      step = 1
      game_loop do
        t += 1
        if t > start && t <= stop
          held += 1
          if held == every || t >= quicken
            held = 0
            step = -step
            dots.each { |d| d.x += step }
          end
        end
        dots.each { |d| d.x += 1 } if t == nudge
      end
    end
  end

  # Sprites of one 16×16 square each, each a pixel to and fro on every pass.
  def self.squares(count)
    VBlank.game("SQUARES", consoles: %i[snes]) do
      screen :tiled
      image(:big, "r" => :red) { (["r" * 16] * 16).join("\n") }
      squares = Array.new(count) { |n| sprite :"big#{n}", image: :big, at: [(n % 8) * 28, 8 + ((n / 8) * 20)] }
      step = 1
      game_loop do
        step = -step
        squares.each { |b| b.x += step }
      end
    end
  end

  # Eight sprites of +pieces+ pieces of 8×8 each, four pieces across, each a pixel to and fro on
  # every pass.
  def self.blocks(pieces)
    VBlank.game("BLOCKS", consoles: %i[snes]) do
      screen :tiled
      places = Array.new(64) { 1 }
      image :block, pieces: Array.new(pieces) { |n| [(n % 4) * 8, (n / 4) * 8, places] }, colors: %i[transparent red]
      blocks = Array.new(8) { |n| sprite :"block#{n}", image: :block, at: [(n % 4) * 48, 16 + ((n / 4) * 48)] }
      step = 1
      game_loop do
        step = -step
        blocks.each { |b| b.x += step }
      end
    end
  end

  # Ten sprites walking off every edge, going and coming back, and changing between a picture
  # +side+ pixels across and down and one of 24×16: with +side+ 8, mostly small pieces; with 16,
  # as many squares of 16×16 as small ones.
  def self.comings(side)
    VBlank.game("COMINGS", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * side] * side).join("\n") }
      image(:wide, "g" => :green) { (["g" * 24] * 16).join("\n") }
      walkers = Array.new(10) do |n|
        sprite :"w#{n}", facing: { small: :dot, large: :wide }, at: [n * 26, 8 + (n * 20)]
      end
      t = 0
      game_loop do
        t += 1
        walkers.each_with_index do |w, n|
          w.move((n % 3).zero? ? -7 : 7, n.even? ? -5 : 5)
          w.x = 262 if w.x < -28
          w.x = -28 if w.x > 262
          w.y = 230 if w.y < -20
          w.y = -20 if w.y > 230
          w.hide if ((t + n) & 7) == 1
          w.show if ((t + n) & 7) == 4
          w.face :large if ((t + n) & 15) == 6
          w.face :small if ((t + n) & 15) == 13
        end
      end
    end
  end

  # Ten sprites of sixteen pieces, 160 pieces where the table has 128 entries, then two of them,
  # turn about, each long enough for the sprites to be left as they are.
  def self.too_many
    VBlank.game("TOOMANY", consoles: %i[snes]) do
      screen :tiled
      places = Array.new(64) { 1 }
      image :block, pieces: Array.new(16) { |n| [(n % 4) * 8, (n / 4) * 8, places] }, colors: %i[transparent red]
      blocks = Array.new(10) { |n| sprite :"b#{n}", image: :block, at: [(n % 5) * 48, 16 + ((n / 5) * 48)] }
      t = 0
      game_loop do
        t += 1
        blocks.drop(2).each { |b| b.hide if (t & 31) == 16 }
        blocks.drop(2).each { |b| b.show if (t & 31) == 0 }
      end
    end
  end

  # Two sprites stepping through places that do not fit sixteen bits, or fit them only as a number
  # with no sign, where coming round would put them on the screen, every +hold+ passes.
  def self.far_places(hold: 1)
    VBlank.game("FAR", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      places = table :places, [100, 65_535, 65_546, -65_530, -70_000, 32_767, 40_000, -3, 250, 131_072],
                     width: :word
      across = sprite :across, image: :dot, at: [0, 40]
      down = sprite :down, image: :dot, at: [60, 0]
      t = 0
      held = 0
      game_loop do
        held += 1
        if held == hold
          held = 0
          t += 1
          t = 0 if t == 10
          across.x = places[t]
          down.y = places[t]
        end
      end
    end
  end

  # More sprites placed in a pass than the 128 it notes, and the last of them still taking
  # entries: a draw order's list written by hand, naming a sprite off the screen +ahead+ times,
  # then six on it, +shown+ times in turn, two of those left of the screen. The builder's own
  # order names each sprite once. The first and fourth of the six stand +shift+ pixels right of
  # their places, and with +steps+ they go there and back every ten passes.
  def self.more_than_noted(ahead: 130, shown: 6, shift: 0, steps: nil)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :tiled
      image(:big, "r" => :red) { (["r" * 16] * 16).join("\n") }
      sprite :away, image: :big, at: [300, 0]
      six = Array.new(6) do |n|
        sprite :"on#{n}", image: :big, at: [(n < 2 ? -8 : n * 30) + ((n % 3).zero? ? shift : 0), 20 + (n * 20)]
      end
      order = list(:order, capacity: 136, width: :byte)
      ahead.times { order.push 0 }
      shown.times { |n| order.push((n % 6) + 1) }
      game_loop do
        next unless steps

        every(10) do
          six[0].x += steps
          six[3].x += steps
        end
        every(20) do
          six[0].x -= steps * 2
          six[3].x -= steps * 2
        end
      end
    end
    builder.finalize_program
    builder.program.tap { |program| order_by_hand(program) }
  end

  def self.order_by_hand(program)
    build = VBlank::IR::Build
    program.walk.select { |node| node.kind == :present_objects }.each do |drawn|
      run = build::DrawOrder.new(objects: drawn.names, order: :order)
      ordered = build.present_objects(drawn.names, orders: [run])
      beside = drawn.parent.children
      beside[beside.index(drawn)] = ordered
      ordered.parent = drawn.parent
    end
  end

  # One sprite standing at 100 across and down, then away at 65,636 one way, whose low half is
  # 100, then at 100 again, long enough at each to be left as it is.
  def self.away_and_back(coordinate)
    VBlank.game("AWAY", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      dot = sprite :dot, image: :dot, at: [100, 100]
      t = 0
      game_loop do
        t += 1
        if coordinate == :across
          dot.x = 65_636 if t == 12
          dot.x = 100 if t == 24
        else
          dot.y = 65_636 if t == 12
          dot.y = 100 if t == 24
        end
      end
    end
  end

  # 127 dots and, in front of them all, a sprite that is a square of 16×16 or a dot, so the
  # table's 128 entries are full and the last placed sprite has entry nought. All the dots step
  # at the passes 12 and 13, and the sprite in front turns into a dot at the second.
  def self.front_shrinks
    VBlank.game("FRONT", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:big, "g" => :green) { (["g" * 16] * 16).join("\n") }
      dots = Array.new(127) { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      front = sprite :front, facing: { large: :big, small: :dot }, at: [120, 140]
      t = 0
      game_loop do
        t += 1
        dots.each { |d| d.x += 1 } if t == 12 || t == 13
        front.face :small if t == 13
      end
    end
  end

  # A sprite of one piece and one of +across+ pixels walking out of the left edge and back,
  # standing at each place long enough to be left as they are, beside one that never moves. So
  # each step is taken in a pass that compares, and is a place left of nought for both ways of
  # placing. With 16 across, the game has squares of 16×16; with 8, only small pieces.
  def self.left_edge(across)
    VBlank.game("EDGE", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:big, "r" => :red) { (["r" * across] * 16).join("\n") }
      sprite :corner, image: :dot, at: [100, 100]
      dot = sprite :dot, image: :dot, at: [6, 40]
      big = sprite :big, image: :big, at: [6, 80]
      held = 0
      step = -3
      game_loop do
        held += 1
        if held == 8
          held = 0
          dot.x += step
          big.x += step
          step = -step if dot.x < -16 or dot.x > 4
        end
      end
    end
  end

  # +count+ things of a pool, drawn by it, each standing still or, +moving+, a pixel to and fro
  # on every pass.
  def self.pooled_dots(count, moving:)
    VBlank.game("POOLED", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      things = pool :thing, x: 0, y: 0, capacity: count, image: :dot
      count.times { |n| things.spawn(x: (n % 16) * 14, y: 8 + ((n / 16) * 14)) }
      step = 1
      game_loop do
        if moving
          step = -step
          things.each { |t| t.x += step }
        end
      end
    end
  end

  # A sprite of one piece and one of two that take turns in front, a frame each, and +count+ dots
  # standing. Declared +before+ the dots, the two are placed first, so at each swap every dot's
  # entries start somewhere else; declared after them, they are placed last.
  def self.taking_turns(count, before: true)
    VBlank.game("TURNS", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:two, "g" => :green) { (["g" * 16] * 8).join("\n") }
      pair = lambda do
        [sprite(:one_piece, image: :dot, at: [100, 190]),
         sprite(:two_pieces, image: :two, at: [104, 190])]
      end
      turns = pair.call if before
      count.times { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      turns ||= pair.call
      draw_in_order(*turns, take_turns: true)
      game_loop { }
    end
  end

  # A sprite placed first that is one piece and two, turn about on every pass, and +count+ dots.
  def self.changing_size(count)
    VBlank.game("SIZES", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:two, "g" => :green) { (["g" * 16] * 8).join("\n") }
      changing = sprite :changing, facing: { one: :dot, both: :two }, at: [100, 190]
      count.times { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      t = 0
      game_loop do
        t += 1
        if t.even?
          changing.face :one
        else
          changing.face :both
        end
      end
    end
  end

  # +count+ dots that stand, all changing picture together every +every+ passes (a power of two).
  def self.changing_pictures(count, every: 1)
    VBlank.game("PICTURES", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:other, "g" => :green) { (["g" * 8] * 8).join("\n") }
      dots = Array.new(count) do |n|
        at = [(n % 16) * 14, 8 + ((n / 16) * 14)]
        sprite :"dot#{n}", facing: { one: :dot, two: :other }, at: at
      end
      t = 0
      game_loop do
        t += 1
        if (t & every) == 0
          dots.each { |d| d.face :one }
        else
          dots.each { |d| d.face :two }
        end
      end
    end
  end

  # +count+ dots that step every fifth pass until the 120th, then stand, all change picture at the
  # pass 239 and all step a pixel at the pass 240.
  def self.stand_broken_once(count)
    VBlank.game("BROKEN", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:other, "g" => :green) { (["g" * 8] * 8).join("\n") }
      dots = Array.new(count) do |n|
        at = [(n % 16) * 14, 8 + ((n / 16) * 14)]
        sprite :"dot#{n}", facing: { one: :dot, two: :other }, at: at
      end
      t = 0
      held = 0
      step = 1
      game_loop do
        t += 1
        if t <= 120
          held += 1
          if held == 5
            held = 0
            step = -step
            dots.each { |d| d.x += step }
          end
        end
        dots.each { |d| d.face :two } if t == 239
        dots.each { |d| d.x += 1 } if t == 240
      end
    end
  end

  # +count+ dots parked past the left edge, as a game keeps the ones it is not using.
  def self.parked(count)
    VBlank.game("PARKED", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      count.times { |n| sprite :"dot#{n}", image: :dot, at: [-100, 8 + (n * 4)] }
      game_loop { }
    end
  end

  # Clocks a pass in the routines that keep the sprite table, by the start of each one's name.
  private def clocks_a_pass(game, after: 12, frames: 20)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    labels = rom.built.code.map { |name, address| [address, name.to_s] }.sort
    starts = labels.map(&:first)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "placing") do |core|
      after.times { core.run_frame }
      core.take_processor_time
      first = core.wram_read32(rom.built.waits_counted_at)
      spent = { "rt_sprite_place" => 0, "rt_sprites_" => 0, "routine __stacking_pool_" => 0 }
      frames.times do
        core.run_frame
        core.take_processor_time.each do |address, clocks|
          at = starts.bsearch_index { |start| start > address } || labels.length
          routine = spent.keys.find { |name| labels[at - 1][1].start_with?(name) }
          spent[routine] += clocks if routine
        end
      end
      passes = core.wram_read32(rom.built.waits_counted_at) - first
      spent.transform_values { |clocks| clocks / passes }
    end
  end

  # A piece past a sprite's first is the same work as the console game's: its place tested against
  # the screen and the piece written into the next entry.
  def test_each_piece_of_a_sprite_costs_about_what_a_console_games_does
    few = clocks_a_pass(self.class.blocks(1))
    many = clocks_a_pass(self.class.blocks(16))
    a_piece = (many["rt_sprite_place"] - few["rt_sprite_place"]) / (8 * 15)

    assert_operator a_piece, :<=, 800
  end

  # A sprite of one piece that moved is its pose checked, what it shows noted for a reader, its
  # place tested to fit sixteen bits, and its piece. The number is that placing in a writing pass,
  # which is what it cost before sprites that stood were left in the table, plus a quarter of what
  # the one writing pass in four that counts the sprites standing adds: a compare of its place with
  # the note, and the count. The room left is under fifty clocks, two or three instructions of the
  # writing path, so a change that trips it has made every moving sprite dearer.
  def test_a_sprite_of_one_piece_that_moves_costs_under_three_of_a_console_games_pieces
    spent = clocks_a_pass(self.class.moving_dots(SPRITES))

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 2050
  end

  # A sprite that has not changed is in the sprite table already: its place compared with the note
  # of what was placed last, and nothing written. What is left is its pose to its picture, whose
  # it is noted, and three compares, and the budget for that is under three fifths of placing one.
  def test_a_sprite_that_stands_still_is_left_in_the_table
    spent = clocks_a_pass(self.class.dots(SPRITES))

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 1150
  end

  # After the last sprite moves, a few passes and each is left in the table again.
  def test_sprites_that_stop_are_soon_left_in_the_table
    spent = clocks_a_pass(self.class.moving_dots(SPRITES, stop: 30), after: 40)

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 1150
  end

  # Both routines together, a pass, over a number of frames that every period divides.
  private def table_clocks_a_pass(game, after:)
    clocks_a_pass(game, after: after, frames: 120).values.sum
  end

  # Sprites that all step together every few passes, as a formation or a slow walker does, stand
  # too short a time for leaving them to pay. Before sprites that stood still were left in the
  # table, these 64 cost 126,240 clocks a pass however often they stepped; 5% over that is the
  # most they can cost now.
  def test_sprites_that_step_together_now_and_then_cost_about_what_placing_them_does
    every_fifth = table_clocks_a_pass(self.class.moving_dots(SPRITES, every: 5), after: 60)
    every_eighth = table_clocks_a_pass(self.class.moving_dots(SPRITES, every: 8), after: 60)

    assert_operator every_fifth, :<=, 132_550
    assert_operator every_eighth, :<=, 132_550
  end

  # A board that stepped often, so that leaving its sprites never paid, is compared again once it
  # has stood long enough.
  def test_a_board_that_stands_long_after_stepping_often_is_left_in_the_table
    spent = clocks_a_pass(self.class.moving_dots(SPRITES, every: 5, stop: 120), after: 220)

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 1150
  end

  # Sprites that stood long enough to be left in the table, and then all move on every pass,
  # cost what moving ones do.
  def test_sprites_that_start_moving_after_standing_are_soon_placed_as_moving_ones
    spent = table_clocks_a_pass(self.class.moving_dots(SPRITES, start: 30), after: 60)

    assert_operator spent, :<=, 132_550
  end

  # The passes standing that lead to comparing are passes running: sprites that moved between
  # them start the count again. Stepping every third pass for a long while and then on every
  # pass, the sprites are placed as moving ones.
  def test_passes_standing_long_ago_do_not_set_moving_sprites_comparing
    spent = table_clocks_a_pass(self.class.moving_dots(SPRITES, every: 3, quicken: 200), after: 230)

    assert_operator spent, :<=, 132_550
  end

  # A long stand makes up for comparing that did not pay before it, so after the next move the
  # sprites are compared again as soon as at first.
  def test_after_a_long_stand_the_next_move_is_soon_left_in_the_table_again
    spent = clocks_a_pass(self.class.moving_dots(SPRITES, every: 5, stop: 120, nudge: 240), after: 256)

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 1150
  end

  # Comparing that saves nothing is work on top of the writing. A sprite can stand where it did and
  # still be written: its picture changed, a sprite before it took another number of entries, or it
  # is off the left edge, where no place is left alone. Where that is most sprites, pass after pass,
  # comparing has to stop as it does for sprites that move. Each number is what the game costs a
  # pass built never to compare, writing every sprite in full, and 5% over it.
  def test_a_pair_taking_turns_ahead_of_the_rest_costs_about_what_placing_them_does
    assert_operator table_clocks_a_pass(self.class.taking_turns(48), after: 60), :<=, 107_700
  end

  def test_a_first_sprite_changing_size_every_pass_costs_about_what_placing_them_does
    assert_operator table_clocks_a_pass(self.class.changing_size(48), after: 60), :<=, 105_400
  end

  def test_sprites_changing_picture_every_pass_cost_about_what_placing_them_does
    assert_operator table_clocks_a_pass(self.class.changing_pictures(48), after: 60), :<=, 102_800
  end

  def test_sprites_parked_past_the_left_edge_cost_about_what_placing_them_does
    assert_operator table_clocks_a_pass(self.class.parked(48), after: 60), :<=, 97_700
  end

  # A break costs what it breaks. Where only the two that take turns are written anew, the 48 placed
  # before them are left in the table: 70,000 is room over that, and well under the 100,000 or so
  # that writing them all costs.
  def test_a_pair_taking_turns_after_the_rest_leaves_the_rest_in_the_table
    spent = table_clocks_a_pass(self.class.taking_turns(48, before: false), after: 60)

    assert_operator spent, :<=, 70_000
  end

  # Pictures that all change together once in a while cost that one pass: comparing that has paid
  # goes on after it, so the passes between are as cheap as standing ones, under the same 70,000.
  def test_sprites_changing_picture_now_and_then_are_left_in_the_table_between
    spent = table_clocks_a_pass(self.class.changing_pictures(48, every: 16), after: 60)

    assert_operator spent, :<=, 70_000
  end

  # A spell that had paid and is then broken keeps its credit: the move on the next pass is not held
  # against comparing, and the sprites are compared again as soon as at first.
  def test_a_long_stand_broken_once_still_counts_as_paid
    spent = clocks_a_pass(self.class.stand_broken_once(SPRITES), after: 256)

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 1150
  end

  # A square of 16×16 is one entry, at the cost of a piece of 8×8: where the game's pieces are
  # mostly squares, a pass starts with every entry's size set and only a small piece writes its own.
  def test_a_square_costs_about_what_a_small_piece_does
    small = clocks_a_pass(self.class.moving_dots(SPRITES))
    big = clocks_a_pass(self.class.squares(SPRITES))

    assert_operator (big["rt_sprite_place"] - small["rt_sprite_place"]) / SPRITES, :<=, 150
  end

  # Where the game's pieces are mostly small, a pass starts with every entry's size small, and
  # it is the few squares that write their own: a small piece costs what it does in a game with
  # no square at all.
  def test_a_small_piece_among_a_few_squares_costs_what_one_alone_does
    alone = clocks_a_pass(self.class.moving_dots(SPRITES))
    among = clocks_a_pass(self.class.moving_dots(SPRITES, square: true))

    assert_operator (among["rt_sprite_place"] - alone["rt_sprite_place"]) / SPRITES, :<=, 150
  end

  # A game that shows no sprite carries neither the routine that places one nor the memory kept
  # for leaving one in the table.
  def test_a_game_that_shows_no_sprite_carries_nothing_that_keeps_them
    picture = VBlank::IR::Backends::SNES::Runtime::Picture
    game = VBlank.game("NONE", consoles: %i[snes]) do
      screen :bitmap
      fill_rect 0, 0, 8, 8, :red
      game_loop { }
    end
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)

    assert_empty rom.built.code.map { |name, _| name.to_s }.grep(/\Art_sprite_place/)
    assert_empty rom.built.runtime.keys & [picture::ENTRY_BITS, picture::STILL_PASSES]
  end

  # The order of a pool's things changes only as one comes or goes: on a pass where none does,
  # moving or not, nothing is rebuilt and nothing copied.
  def test_a_pool_whose_things_stay_copies_none_of_them
    [false, true].each do |moving|
      clocks = clocks_a_pass(self.class.pooled_dots(SPRITES, moving: moving))

      assert_operator clocks["routine __stacking_pool_"] / SPRITES, :<=, 50, "moving: #{moving}"
    end
  end

  # A pool's sprites read its order, so a room of things that stand or creep leaves a third of
  # the frame for the game. Copying each thing into lists of its own every pass, 97 of them
  # took more than the whole frame.
  def test_ninety_seven_things_of_a_pool_leave_a_third_of_the_frame
    rom = self.class.pooled_dots(97, moving: false).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    labels = rom.built.code.map { |name, address| [address, name.to_s] }.sort
    starts = labels.map(&:first)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "pooled") do |core|
      30.times { core.run_frame }
      core.take_processor_time
      first = core.wram_read32(rom.built.waits_counted_at)
      busy = 0
      30.times do
        core.run_frame
        core.take_processor_time.each do |address, clocks|
          at = starts.bsearch_index { |start| start > address } || labels.length
          busy += clocks unless labels[at - 1][1].start_with?("rt_sleep_until_vblank")
        end
      end

      assert_operator busy / (core.wram_read32(rom.built.waits_counted_at) - first), :<=, 357_368 * 2 / 3
    end
  end

  # The console's whole table of sprites standing still is a pass every frame.
  def test_a_full_table_of_sprites_keeps_up_with_the_screen
    rom = self.class.dots(128).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    passes = VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "full") do |core|
      12.times { core.run_frame }
      first = core.wram_read32(rom.built.waits_counted_at)
      30.times { core.run_frame }
      core.wram_read32(rom.built.waits_counted_at) - first
    end

    assert_equal 30, passes
  end

  # A pass that shows the sprites the last one showed has no entry to hide: the table's upkeep is
  # its upper bits and the pass's count, not a turn for every entry, moving or still.
  def test_sprites_that_stay_cost_the_tables_upkeep_nothing_each
    moving = clocks_a_pass(self.class.moving_dots(SPRITES))
    still = clocks_a_pass(self.class.dots(SPRITES))

    assert_operator moving["rt_sprites_"], :<=, 2000
    assert_operator still["rt_sprites_"], :<=, 2000
  end

  # How many of the table's 128 entries are on the screen after each frame.
  private def entries_shown_each_frame(game, frames:)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "entries") do |core|
      Array.new(frames) do
        core.run_frame
        (0...128).count { |entry| core.oam.getbyte((entry * 4) + 1) != HIDDEN_Y }
      end
    end
  end

  # A sprite past the table's last entry is left out, and the entries a pass no longer writes are
  # hidden again: all 128 show while all the sprites do, and 32 for the two that stay.
  def test_a_full_table_empties_again
    shown = entries_shown_each_frame(self.class.too_many, frames: 60).drop(10)

    assert_equal [32, 128], shown.uniq.sort
  end

  # The sprite table after each of +frames+ frames: every entry's four bytes and its two bits.
  private def tables_of(rom, frames:)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "tables") do |core|
      Array.new(frames) do
        core.run_frame
        core.oam.byteslice(0, 544)
      end
    end
  end

  # A full table left standing holds what writing it put there, and again after sprites past the
  # first two have gone and come back.
  def test_a_full_table_left_standing_holds_what_was_written
    rom = self.class.too_many.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    tables = tables_of(rom, frames: 100)
    written = tables[2]

    assert_equal [written] * 4, tables.values_at(14, 40, 45, 76)
  end

  # So does one with more sprites placed than a pass notes. A writing pass's table is the answer:
  # a reader is told of 128 sprites, so the interpreter's list of 136 is no comparison.
  def test_sprites_placed_past_what_a_pass_notes_are_written_in_every_pass
    rom = VBlank::IR::Backends::SNES.new.build(self.class.more_than_noted, title: "MANY")
    tables = tables_of(rom, frames: 30).drop(4)
    shown = (0...128).count { |entry| tables.first.getbyte((entry * 4) + 1) != HIDDEN_Y }

    assert_equal 6, shown
    assert_equal 1, tables.uniq.length
  end

  # The console's state saved part way and put back plays on to the same sprite table.
  def test_a_state_put_back_plays_on_to_the_same_table
    rom = self.class.too_many.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "restored") do |core|
      play = lambda do
        Array.new(40) do
          core.run_frame
          core.oam.byteslice(0, 544)
        end
      end
      12.times { core.run_frame }
      state = core.serialize
      first = play.call
      core.unserialize(state)

      assert_equal first, play.call
    end
  end

  # A sprite that stood still and then went past sixteen bits, or to a number that would come
  # round onto the screen, is not left where it was.
  def test_still_sprites_moved_far_off_the_screen_are_not_on_it
    shown = entries_shown_each_frame(self.class.far_places(hold: 8), frames: 100).drop(15).first(80)

    assert_equal({ 0 => 56, 1 => 8, 2 => 16 }, shown.tally)
  end

  # The table after each frame of a build of +program+.
  private def tables_of_program(program, frames:)
    tables_of(VBlank::IR::Backends::SNES.new.build(program, title: "MANY"), frames: frames)
  end

  # How many sprites the last pass noted, after each frame that ended between two passes.
  private def noted_each_frame(program, frames:)
    picture = VBlank::IR::Backends::SNES::Runtime::Picture
    rom = VBlank::IR::Backends::SNES.new.build(program, title: "MANY")
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "noted") do |core|
      Array.new(frames) do
        core.run_frame
        core.wram_read32(rom.built.runtime.fetch(picture::DRAWN)) & 0xFFFF
      end.reject { |count| count.anybits?(picture::NOTES_OPEN) }
    end
  end

  # A pass notes 128 sprites and no more, however many it places, comparing them or not.
  def test_a_pass_notes_no_sprite_past_the_128th
    counts = noted_each_frame(self.class.more_than_noted(ahead: 125, steps: 4), frames: 60).drop(4)

    assert_equal [128], counts.uniq
  end

  # A full table whose last eight entries are written by calls past what a pass notes holds what
  # writing it put there once its passes compare.
  def test_entries_written_past_what_a_pass_notes_stay_as_written
    tables = tables_of_program(self.class.more_than_noted(ahead: 8, shown: 128), frames: 40)

    assert_equal 1, tables.drop(6).uniq.length
  end

  # Sprites that step among the first 128 a pass places and among those past them are where a
  # writing pass puts them at each of their two places, on every frame.
  def test_sprites_past_and_before_what_a_pass_notes_step_as_they_would_be_written
    here = tables_of_program(self.class.more_than_noted(ahead: 125), frames: 6).last
    there = tables_of_program(self.class.more_than_noted(ahead: 125, shift: 4), frames: 6).last
    seen = tables_of_program(self.class.more_than_noted(ahead: 125, steps: 4), frames: 60).drop(4)

    assert_equal 2, seen.uniq.length
    assert(seen.all? { |table| table == here || table == there }, "a table is neither written one")
    assert_operator seen.chunk_while { |a, b| a == b }.count, :>=, 5
  end

  # A sprite that stood long enough to be left in the table, and then went to a number whose low
  # half is where it stood, goes off the screen, and comes back when it returns.
  def test_a_sprite_gone_to_the_same_low_half_is_not_left_where_it_was
    %i[across down].each do |coordinate|
      shown = entries_shown_each_frame(self.class.away_and_back(coordinate), frames: 36).drop(3)

      assert_equal [1, 0, 1], shown.chunk_while { |a, b| a == b }.map(&:first), coordinate.to_s
    end
  end

  # The size of a full table's entry nought, which the passes that write change, is the size
  # written when passes compare again. Its bit is the second of the upper table's first byte.
  def test_a_full_tables_last_entry_keeps_the_size_written_while_comparing_was_off
    rom = self.class.front_shrinks.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    large = tables_of(rom, frames: 40).map { |table| table.getbyte(512).anybits?(2) }

    assert large[8]
    refute large.last
  end

  def test_sprites_out_of_the_left_edge_are_the_interpreters
    game_player.run(self.class.left_edge(16).program(console: :snes), frames: 140)
    game_player.run(self.class.left_edge(8).program(console: :snes), frames: 140)
  end

  def test_sprites_coming_and_going_are_the_interpreters
    game_player.run(self.class.comings(8).program(console: :snes), frames: 90)
  end

  def test_squares_coming_and_going_are_the_interpreters
    game_player.run(self.class.comings(16).program(console: :snes), frames: 90)
  end

  # A pass shows both sprites at 100 and at -3, the one going across alone at 250, and neither at
  # the other seven places.
  def test_sprites_far_off_the_screen_are_not_on_it
    shown = entries_shown_each_frame(self.class.far_places, frames: 20).drop(10)

    assert_equal({ 0 => 7, 1 => 1, 2 => 2 }, shown.tally)
  end

  def test_sprites_written_where_they_stand_are_the_interpreters
    games = [self.class.taking_turns(20), self.class.changing_size(20),
             self.class.changing_pictures(20, every: 16), self.class.parked(20)]
    games.each do |game|
      game_player.run(game.program(console: :snes), frames: 90)
    end
  end

  def test_the_sprites_are_the_interpreters
    game_player.run(self.class.dots(SPRITES).program(console: :snes), frames: 3)
    game_player.run(self.class.blocks(16).program(console: :snes), frames: 3)
  end
end
