# frozen_string_literal: true

require "test_helper"
require "stringio"

# How much of a game a build reads, counted for small games of the shapes that once made a build
# take minutes: readings (the times the whole game is read) and bodies (the lists of lines walked
# in all of them). Both are the same on every machine, so each is held exactly. A change that moves
# one has a reason to say: see the table of readings in
# docs/plain-ruby-compiler/where-it-sits-and-build-speed.md.
class TestReadingCounts < Minitest::Test
  # A thing drawn as a sprite that carries a number besides where it is.
  Walker = Struct.new(:x, :y, :health) { drawn_as :dot }

  # The game's own code that puts a Walker in, as one with a keyword a caller may leave out does.
  class Nursery
    def initialize
      @health = [3, 1, 2]
      @walkers = Array.new(capacity: 4)
    end

    def put(kind, health: nil)
      @walkers << Walker.new(x: kind * 10, y: 10, health: health.nil? ? @health[kind] : health)
    end
  end

  # Eight copies of one method, alike but for a number, which the build makes one routine.
  class Tally
    def initialize = (@sums = [0, 0, 0, 0, 0, 0, 0, 0])

    def add(place, pass)
      v = pass + place
      @sums[v & 7] += v
      @sums[(v + 1) & 7] += v
      @sums[(v + 2) & 7] += v
      @sums[(v + 3) & 7] += v
      @sums[(v + 4) & 7] += v
      @sums[(v + 5) & 7] += v
      @sums[(v + 6) & 7] += v
      @sums[(v + 7) & 7] += v
    end

    def add_all(pass)
      8.times { |i| add(i + 9, pass) }
    end

    def first = @sums[0]
  end

  # Three classes, each holding the next, whose Array of the first is read at a place worked out.
  class Reach
    attr_reader :hp
    def initialize = @hp = 1
    def grow = @hp += 1
  end

  class Arm
    attr_reader :reach
    def initialize = @reach = Reach.new
  end

  class Body
    attr_reader :arm, :x
    def initialize(x) = (@x = x; @arm = Arm.new)
    def step = (@x += 1; @arm.reach.grow)
  end

  runs_on_the_main_ractor! # a trace on methods of the compiler

  # The readings and bodies of a build of +game+ from nothing.
  private def counts(game)
    readings = bodies = 0
    read = TracePoint.new(:call) { readings += 1 }
    walk = TracePoint.new(:call) { bodies += 1 }
    read.enable(target: VBlank::Cartridge::EvaluatedGame.instance_method(:run_block))
    walk.enable(target: VBlank::RubyCompiler::Exits.instance_method(:walk_lines))
    game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new)
    [readings, bodies]
  ensure
    read.disable
    walk.disable
  end

  # Four sprites picked by number and faced from a table of four, in a game that names +others+
  # Symbols no sprite is faced with.
  private def board(others)
    VBlank.game("BOARD", consoles: %i[gba]) do
      screen :tiled
      faces = { 1 => :dot, 2 => :ring, 3 => :cross, 4 => :box }
      faces.each_value { |name| image(name, "#" => :red) { "########\n" * 8 } }
      modes = (0...others).map { |at| :"mode_#{at}" }
      pieces = (0...4).map { |at| sprite :"piece_#{at}", at: [at * 12, 0], facing: faces.values.to_h { |name| [name, name] } }
      mode = :mode_0
      n = 0
      game_loop do
        n += 1
        mode = modes[n % modes.size]
        pieces[n % 4].face faces.fetch(n % 4 + 1) if mode != :mode_1
      end
    end
  end

  # A background of +kinds+ tiles, whose cells the game writes with a tile's number it works out.
  private def floor_written_by_number(kinds)
    VBlank.game("FLOOR", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      keys = (0...kinds).map { |at| (48 + at).chr }
      tiles :set, keys.to_h { |key| [key, :dot] }
      floor = background :floor, tiles: :set, map: Array.new(20) { keys[0] * 30 }
      cells = Array.new(120) { |at| at % keys.size }
      place = 0
      game_loop do
        place = (place + 1) % 30
        cells[place] = place % keys.size
        8.times { |row| floor.set_tile place, row, cells[((place % 4) * 20) + row] }
      end
    end
  end

  # A game that reads past an Array's end, where one read is tested for nil and the other is not.
  private def game_reading_past_the_end
    VBlank.game("NILS", consoles: %i[gba]) do
      screen :tiled
      items = [1, 2, 3]
      at = sum = seen = 0
      game_loop do
        at += 1
        seen += 1 if items[at & 7]
        last = items[at % 5]
        (0..last).each { |n| sum += n } if at < 0
        draw_number seen + sum, 10, 10, :white
      end
    end
  end

  # Walkers put in by a number worked out, so the read of their health can go past the end.
  private def game_putting_reads_into_drawn_fields
    VBlank.game("WALKERS", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      nursery = Nursery.new
      at = 0
      game_loop do
        at += 1
        nursery.put(at % 5) if at % 60 == 1
        nursery.put(at % 5, health: 5) if at % 90 == 1
      end
    end
  end

  # A routine that setup calls, holding copies of a method that the build makes one.
  private def game_whose_setup_calls_copies
    VBlank.game("COPIES", consoles: %i[gba]) do
      screen :tiled
      at = 0
      tally = Tally.new
      func :add_up do
        tally.add_all(at)
      end
      call :add_up
      game_loop do
        at += 1
        call :add_up
        draw_number tally.first, 10, 10, :white
      end
    end
  end

  def test_the_names_a_game_has_beside_a_tables_do_not_add_to_what_is_read
    assert_equal([2, 100], counts(board(3)))
    assert_equal([2, 100], counts(board(30)))
  end

  def test_the_tiles_a_background_has_do_not_add_to_what_a_worked_out_tile_reads
    few = counts(floor_written_by_number(4))

    assert_equal few, counts(floor_written_by_number(40))
    assert_equal 678, few.last
  end

  def test_a_read_tested_for_nil_costs_one_reading_more
    assert_equal([2, 10], counts(game_reading_past_the_end))
  end

  def test_a_read_written_into_a_drawn_field_costs_no_reading_of_its_own
    assert_equal([2, 29], counts(game_putting_reads_into_drawn_fields))
  end

  # The first reading finds that the first class needs a room of many slots. The objects setup made
  # of it hold those of the other two, so the next reading gives each of them a room too.
  def test_a_chain_of_classes_that_hold_each_other_is_found_in_one_reading
    assert_equal 3, counts(chain).first
  end

  # An object that holds one of two classes, and the first of a chain.
  class Lamp
    attr_reader :hp
    def initialize(hp) = @hp = hp
    def burn = @hp += 1
  end

  class Torch < Lamp
    def burn = @hp += 2
  end

  class Room
    attr_accessor :lamp
    attr_reader :body
    def initialize(lamp) = (@lamp = lamp; @body = Body.new(1))
    def step = (@lamp.burn; @body.step)
    def sum = @lamp.hp + @body.x
  end

  # A field that setup shows holding two classes is a choice, so no room is guessed through it, and
  # the chain beside it is found as ever.
  def test_no_room_is_guessed_through_a_field_that_holds_two_classes
    game = VBlank.game("TWO", consoles: %i[gba]) do
      screen :tiled
      rooms = [Room.new(Lamp.new(1)), Room.new(Torch.new(2))]
      at = 0
      game_loop do
        at = (at + 1) & 1
        rooms[at].step
        draw_number rooms[at].sum, 10, 10, :white
      end
    end

    assert_equal 3, counts(game).first
  end

  # The field is given a Torch in play, which setup does not show, so the room found early for Lamp
  # is wrong. It is dropped, and the rooms of the chain beside it are kept.
  def test_a_wrong_room_is_dropped_and_the_others_are_kept
    game = VBlank.game("ONE", consoles: %i[gba]) do
      screen :tiled
      rooms = [Room.new(Lamp.new(1)), Room.new(Lamp.new(2))]
      torch = Torch.new(9)
      at = n = 0
      game_loop do
        n += 1
        at = (at + 1) & 1
        rooms[at].lamp = torch if n == 5
        rooms[at].step
        draw_number rooms[at].sum, 10, 10, :white
      end
    end

    assert_equal 6, counts(game).first
  end

  # Ruby cannot say where a class inside a module with no name was written: such an object is passed
  # over, and the chain beside it is found as ever.
  def test_an_object_of_a_class_with_no_constant_name_is_passed_over_in_the_walk
    unnamed = Module.new.tap { |home| home.module_eval("class Odd; end", __FILE__, __LINE__) }.const_get(:Odd)

    assert_equal 3, counts(chain(beside: unnamed)).first
  end

  private def chain(beside: nil)
    VBlank.game("CHAIN", consoles: %i[gba]) do
      screen :tiled
      bodies = [Body.new(1), Body.new(2)]
      odd = beside&.new
      at = 0
      game_loop do
        at = (at + 1) & 1
        bodies[at].step
        draw_number bodies[at].arm.reach.hp + bodies[at].x, 10, 10, :white
      end
    end
  end

  # What a routine setup calls writes is learnt from it as the game's lines make it, so making its
  # copies one does not make it new to the next reading.
  def test_copies_made_one_in_a_routine_setup_calls_cost_no_reading
    assert_equal([2, 152], counts(game_whose_setup_calls_copies))
  end

  # Nor does what else the build does to the finished program: here it draws a random number, which
  # a routine keeps, straight into the copy setup made of it.
  def test_a_number_a_routine_setup_calls_draws_costs_no_reading_more
    readings, = counts(VBlank.game("DRAWN", consoles: %i[gba]) do
      screen :tiled, backdrop: :blue
      at = out = 0
      func(:f) { at = rand(1..6) }
      call :f
      k = at
      game_loop do
        call :f
        out = k + at
      end
    end)

    assert_equal 3, readings
  end
end
