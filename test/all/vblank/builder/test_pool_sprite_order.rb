# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A thing drawn facing one of two ways: red then green facing right, green then red facing left.
PoolOrderWalker = Struct.new(:x, :y, :rank) do
  drawn_as facing: { right: :east, left: :west }
end

# A thing drawn as a block of one colour.
PoolOrderChip = Struct.new(:x, :y, :rank, :ink) do
  drawn_as :chip
end

# The y each of three chips starts at, and the chip moved on the tenth pass and on the
# twentieth, with the y it moves to.
PoolOrderMove = Data.define(:ink, :y)
PoolOrderRows = Data.define(:start, :tenth, :twentieth) do
  def self.of(start, tenth:, twentieth:)
    new(start: start, tenth: PoolOrderMove.new(*tenth), twentieth: PoolOrderMove.new(*twentieth))
  end
end

# What a pool's sprites show as things come, go, move, are put in order, started over and put back
# from a save: each thing where it is now, and the right one in front where two overlap. A console's
# build may keep only the order of the things from one pass to the next, so each change comes after
# passes where nothing changed.
class TestPoolSpriteOrder < Minitest::Test
  include CompiledProgram

  PLACED_ORDER_ROWS = Ractor.make_shareable(
    {
      y: PoolOrderRows.of([40, 50, 46], tenth: [0, 54], twentieth: [2, 55]),
      sum: PoolOrderRows.of([52, 40, 42], tenth: [0, 40], twentieth: [1, 55]),
      difference: PoolOrderRows.of([40, 52, 54], tenth: [0, 54], twentieth: [1, 41]),
      y_less_40_000: PoolOrderRows.of([40, 50, 46], tenth: [0, 54], twentieth: [2, 55]),
    },
  )

  # +game+ built for the console the run plays as, so it is laid out as that console's build is.
  private def built(&game)
    compiled_program(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console), &game)
  end

  # Blocks of 16×16 in a pool of three, each its own colour, side by side and overlapping by half,
  # so the pixel two share says which is in front.
  #
  # Passes: 10 the second goes. 20 one comes and fills the pool. 30 one comes to the full pool. 40
  # the newest takes a step. 50 the pool is saved. 60 everything is started over and one comes. 70
  # the save is loaded. 80 everything is started over and nothing comes.
  private def blocks_program
    built do
      screen :tiled
      colors :red, %i[transparent red]
      colors :green, %i[transparent green]
      colors :blue, %i[transparent blue]
      colors :white, %i[transparent white]
      image(:block, width: 16, height: 16, colors: :red, places: [1] * 256)
      things = nil
      kept = nil
      part :play do
        things = pool :thing, x: 0, ink: 0, capacity: 3, image: :block, on_full: :recycle_oldest, y: 40
        kept = save_data(:kept) { keep things }
      end
      things.spawn(x: 40, ink: 0)
      things.spawn(x: 48, ink: 1)
      things.spawn(x: 56, ink: 2)
      t = var :passes, 0
      game_loop do
        t += 1
        things.each { |one| one.remove if one.ink == 1 } if t == 10
        things.spawn(x: 64, ink: 3) if t == 20
        things.spawn(x: 72, ink: 1) if t == 30
        things.each { |one| one.x += 4 if one.ink == 1 } if t == 40
        kept[0].save if t == 50
        if t == 60
          start_over :play
          things.spawn(x: 100, ink: 2)
        end
        kept[0].load if t == 70
        start_over :play if t == 80
        things.each do |one|
          one.draw_with :red if one.ink == 0
          one.draw_with :green if one.ink == 1
          one.draw_with :blue if one.ink == 2
          one.draw_with :white if one.ink == 3
        end
      end
    end
  end

  # Three things that face one of two ways, at places kept with a fraction. Passes: 10 one goes.
  # 20 one comes. 40 one turns round. 50 it moves four pixels and a half. 60 the oldest goes.
  private def walkers_program
    built do
      screen :tiled
      colors :two, %i[transparent red green]
      image(:east, width: 16, height: 16, colors: :two, places: ([1] * 8 + [2] * 8) * 16)
      image(:west, width: 16, height: 16, colors: :two, places: ([2] * 8 + [1] * 8) * 16)
      walkers = Array.new(capacity: 3)
      walkers << PoolOrderWalker.new(40.0, 40, 2)
      walkers << PoolOrderWalker.new(48.0, 40, 1)
      walkers << PoolOrderWalker.new(56.0, 40, 3)
      t = var :passes, 0
      game_loop do
        t += 1
        walkers.delete_if { |w| w.rank == 1 } if t == 10
        walkers << PoolOrderWalker.new(64.0, 40, 1) if t == 20
        walkers.each { |w| w.face :left if w.rank == 3 } if t == 40
        walkers.each { |w| w.x += 4.5 if w.rank == 3 } if t == 50
        walkers.shift if t == 60
      end
    end
  end

  # Three chips put in order by a number of the game's own. Passes: 10 one number changes with
  # nothing coming or going. 20 one chip goes. 30 one comes, in front of the rest. 40 its number
  # changes, with nothing coming or going.
  private def ranked_program
    built do
      screen :tiled
      colors :red, %i[transparent red]
      colors :green, %i[transparent green]
      colors :blue, %i[transparent blue]
      image(:chip, width: 16, height: 16, colors: :red, places: [1] * 256)
      chips = Array.new(capacity: 3)
      chips << PoolOrderChip.new(40, 40, 1, 0)
      chips << PoolOrderChip.new(48, 40, 2, 1)
      chips << PoolOrderChip.new(56, 40, 3, 2)
      draw_in_order(chips) { |chip| chip.rank }
      t = var :passes, 0
      game_loop do
        t += 1
        chips.each { |c| c.rank += 5 if c.ink == 0 } if t == 10
        chips.delete_if { |c| c.ink == 1 } if t == 20
        chips << PoolOrderChip.new(48, 40, 9, 1) if t == 30
        chips.each { |c| c.rank -= 9 if c.ink == 1 } if t == 40
        chips.each do |c|
          c.draw_with :green if c.ink == 1
          c.draw_with :blue if c.ink == 2
        end
      end
    end
  end

  # Three chips each four pixels below the one before, put in order by how low on the screen each
  # is. On the tenth pass the first moves below the others.
  private def lowest_program
    built do
      screen :tiled
      colors :red, %i[transparent red]
      colors :green, %i[transparent green]
      colors :blue, %i[transparent blue]
      image(:chip, width: 16, height: 16, colors: :red, places: [1] * 256)
      chips = Array.new(capacity: 3)
      chips << PoolOrderChip.new(40, 40, 0, 0)
      chips << PoolOrderChip.new(48, 44, 0, 1)
      chips << PoolOrderChip.new(56, 48, 0, 2)
      draw_in_order(chips)
      t = var :passes, 0
      game_loop do
        t += 1
        chips.each { |c| c.y += 10 if c.ink == 0 } if t == 10
        chips.each do |c|
          c.draw_with :green if c.ink == 1
          c.draw_with :blue if c.ink == 2
        end
      end
    end
  end

  # Three chips side by side and overlapping by half, put in order by +key+ of where each is:
  # y alone, the sum of x and y, y less x, or y less 40,000, a number that two bytes do not
  # hold. Each starts at its own y (PLACED_ORDER_ROWS); on the tenth and twentieth passes one
  # is moved, which changes who is in front. +top+ is added to every y, so the things can stand
  # across the top edge of the screen, at a y below nought. With +moved+ :set a move gives the
  # new y outright, so a build knows every y there is and can keep y in two bytes. With :added
  # it adds to y, and nought to x, so a build cannot tell how far either goes.
  private def placed_order_program(key, moved:, top:)
    rows = PLACED_ORDER_ROWS.fetch(key)
    built do
      screen :tiled
      colors :red, %i[transparent red]
      colors :green, %i[transparent green]
      colors :blue, %i[transparent blue]
      image(:chip, width: 16, height: 16, colors: :red, places: [1] * 256)
      chips = Array.new(capacity: 3)
      3.times { |ink| chips << PoolOrderChip.new(40 + (ink * 8), rows.start[ink] + top, 0, ink) }
      case key
      when :y then draw_in_order(chips) { |chip| chip.y }
      when :sum then draw_in_order(chips) { |chip| chip.y + chip.x }
      when :difference then draw_in_order(chips) { |chip| chip.y - chip.x }
      when :y_less_40_000 then draw_in_order(chips) { |chip| chip.y - 40_000 }
      end
      t = var :passes, 0
      drift = var :drift, 0
      first = rows.tenth.ink
      second = rows.twentieth.ink
      first_to = rows.tenth.y + top
      second_to = rows.twentieth.y + top
      first_by = rows.tenth.y - rows.start[first]
      second_by = rows.twentieth.y - rows.start[second]
      game_loop do
        t += 1
        drift += 1 if t == 1000
        if moved == :set
          chips.each do |c|
            c.y = first_to if t == 10 && c.ink == first
            c.y = second_to if t == 20 && c.ink == second
          end
        else
          chips.each do |c|
            c.y += first_by if t == 10 && c.ink == first
            c.y += second_by if t == 20 && c.ink == second
            c.x += drift
          end
        end
        chips.each do |c|
          c.draw_with :green if c.ink == 1
          c.draw_with :blue if c.ink == 2
        end
      end
    end
  end

  # The chips of +placed_order_program+ after passes 6, 16 and 26: the colour in front where the
  # first two overlap and where the last two do, on a row all three cover.
  private def assert_front_by_place(key, fronts)
    %i[set added].product([0, -48]).each do |moved, top|
      [6, 16, 26].zip(fronts).each do |passes, expected|
        program = placed_order_program(key, moved: moved, top: top)
        _, seen = shown(program, passes, pixels: [50, 58], row: 55 + top)

        assert_equal colors(*expected), seen, "#{key}, #{moved}, top #{top}, after pass #{passes}"
      end
    end
  end

  # Where the things of +program+ show on +passes+: their places, left to right, and the colour
  # shown at each of +pixels+ across the row +row+.
  private def shown(program, passes, pixels:, row: 44)
    run = game_player.run(program, frames: passes)
    [run.sprites.map(&:x).sort, pixels.map { |x| run.screen.pixel(x, row) }]
  end

  private def colors(*names) = names.map { |name| VBlank::Graphics::Color.resolve(name) }

  private def blocks(passes, pixels) = shown(blocks_program, passes, pixels: pixels)

  private def walkers(passes, pixels) = shown(walkers_program, passes, pixels: pixels)

  def test_the_oldest_is_in_front_and_each_shows_where_it_is
    assert_equal [[40, 48, 56], colors(:red, :green)], blocks(6, [50, 58])
  end

  def test_a_thing_taken_out_is_gone_and_the_rest_keep_their_order
    assert_equal [[40, 56], colors(:red, :blue)], blocks(16, [42, 60])
  end

  def test_things_that_come_stand_behind_the_older
    assert_equal [[40, 56, 64], colors(:blue, :white)], blocks(26, [68, 74])
  end

  def test_a_full_pool_gives_up_its_oldest_and_the_new_one_stands_behind
    assert_equal [[56, 64, 72], colors(:blue, :white)], blocks(36, [66, 76])
  end

  def test_a_thing_that_only_moves_shows_where_it_went
    assert_equal [[56, 64, 76], colors(:blue, :white, :green)], blocks(46, [66, 78, 90])
  end

  def test_started_over_shows_only_what_came_after
    assert_equal [[100], colors(:blue)], blocks(66, [104])
  end

  def test_loading_a_save_shows_what_was_saved_in_its_order
    assert_equal [[56, 64, 76], colors(:blue, :white, :green)], blocks(76, [66, 78, 90])
  end

  def test_started_over_with_nothing_new_shows_nothing
    assert_equal [[], colors(:black, :black)], blocks(86, [66, 90])
  end

  def test_things_that_face_a_way_show_that_picture_with_the_oldest_in_front
    assert_equal [[40, 48, 56], colors(:green, :green)], walkers(6, [50, 58])
    assert_equal [[40, 56], colors(:green, :red)], walkers(16, [50, 58])
    assert_equal [[40, 56, 64], colors(:red, :green)], walkers(26, [58, 66])
  end

  def test_a_thing_that_turns_round_and_moves_shows_it
    assert_equal [[40, 56, 64], colors(:green)], walkers(46, [58])
    assert_equal [[40, 60, 64], colors(:green)], walkers(56, [62])
  end

  def test_shifting_takes_the_oldest
    assert_equal [[60, 64], colors(:red)], walkers(66, [74])
  end

  def test_an_order_by_a_number_of_the_game_follows_it_when_nothing_comes_or_goes
    assert_equal [[40, 48, 56], colors(:green, :blue)], shown(ranked_program, 6, pixels: [50, 58])
    assert_equal [[40, 48, 56], colors(:red, :blue)], shown(ranked_program, 16, pixels: [50, 58])
  end

  # The first picture drawn after a thing comes or goes: a number left from before would show there.
  def test_an_order_by_a_number_of_the_game_takes_in_a_thing_that_comes_or_goes
    assert_equal [[40, 56], colors(:red, :blue)], shown(ranked_program, 20 + framework_drawing_lag, pixels: [50, 58])
    assert_equal [[40, 48, 56], colors(:green, :green)], shown(ranked_program, 30 + framework_drawing_lag, pixels: [50, 58])
    assert_equal [[40, 48, 56], colors(:red, :blue)], shown(ranked_program, 40 + framework_drawing_lag, pixels: [50, 58])
  end

  def test_an_order_by_how_low_things_are_follows_a_thing_that_moves
    assert_equal [[40, 48, 56], colors(:green)], shown(lowest_program, 6, pixels: [50], row: 52)
    assert_equal [[40, 48, 56], colors(:red)], shown(lowest_program, 16, pixels: [50], row: 52)
  end

  def test_an_order_by_a_block_that_gives_y_is_right_above_and_below_the_top_edge
    assert_front_by_place(:y, [%i[green green], %i[red green], %i[red blue]])
  end

  def test_an_order_by_a_sum_of_two_places_is_right
    assert_front_by_place(:sum, [%i[red blue], %i[green blue], %i[green green]])
  end

  def test_an_order_by_a_difference_of_two_places_is_right
    assert_front_by_place(:difference, [%i[green green], %i[red green], %i[red blue]])
  end

  def test_an_order_by_a_number_past_two_bytes_is_right_above_and_below_the_top_edge
    assert_front_by_place(:y_less_40_000, [%i[green green], %i[red green], %i[red blue]])
  end
end
