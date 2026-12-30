# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A thing a shelf holds.
HolderThing = Struct.new(:x)

# A thing drawn as a sprite.
HolderDrop = Struct.new(:x, :y, :speed) { drawn_as :drop }

# A part with two fields.
class HolderShelf
  def initialize(first, second = nil)
    @first = first
    @second = second
  end
end

# A part whose method makes new drawn things on each call.
class HolderMaker
  def initialize = @columns = [8, 24]
  def fresh = @columns.each_cons(1).map { |(column)| HolderDrop.new(column, 40, 1) }
end

# Places that fails where an Array's parts are listed with #parts, which builds an [index, item]
# pair for every item of it.
class HolderPlacesWithoutArrayPairs < VBlank::RubyCompiler::Places
  def parts(object) = object.is_a?(Array) ? raise("a pair was built for each item") : super
end

# The walk of the graph of setup's objects that says who holds what (RubyCompiler::Places).
class TestPlacesHolderWalk < Minitest::Test
  include RubyAnswers

  # A table of numbers that two parts hold is held by two places, and is one of setup's Arrays. The
  # walk lists no part for the numbers in it.
  def test_an_array_of_numbers_held_by_two_owners_is_counted_twice_without_listing_its_numbers
    table = Array.new(2_000) { |at| at % 5 }
    thing = HolderThing.new(1)
    block = game_block(HolderShelf.new(table, [thing]), HolderShelf.new(table))
    places = places_of(block, HolderPlacesWithoutArrayPairs)

    seen = []
    places.each_object_held_by_setup { |object| seen << object }

    assert_equal 2, seen.count { |object| object.equal?(table) }
    assert_equal 1, places.holder_index.times_held(thing)
    assert(places.setup_arrays.any? { |array| array.equal?(table) })
  end

  # While a walk runs, one walk of setup's objects answers for every Array asked, until something
  # is given another holder: a part, a Hash or a local made or changed after the first answer.
  def test_a_holder_that_appears_after_the_first_answer_is_counted
    thing = HolderThing.new(1)
    block = game_block(HolderShelf.new(thing), nil)
    places = places_of(block)
    places.while_walking do
      assert_equal 1, places.holder_index.times_held(thing)
      places.note_made(HolderShelf.new(thing), [:body, :scene, :box, "a.rb", 1])
      assert_equal 2, places.holder_index.times_held(thing)
      places.note_made_hash({ at: thing }, [:hash_made_on_line_3_column_4])
      assert_equal 3, places.holder_index.times_held(thing)
      block.local_variable_set(:other, thing)
      places.locals_changed!
      assert_equal 4, places.holder_index.times_held(thing)
    end
  end

  # One more block of the same `self` adds its own locals to the roots, and nothing else.
  def test_a_local_of_a_later_block_is_counted
    thing = HolderThing.new(1)
    owner = Object.new
    first = block_of(owner, HolderShelf.new(thing))
    second = block_of(owner, thing)
    places = places_of(first)
    places.while_walking do
      assert_equal 1, places.holder_index.times_held(thing)
      places.note_root(second)

      assert_equal 2, places.holder_index.times_held(thing)
    end
  end

  # A part whose method has a game block of its own holds what its fields hold.
  def test_a_part_that_is_the_self_of_a_block_is_counted
    thing = HolderThing.new(1)
    places = places_of(game_block(HolderShelf.new(thing), nil))
    places.while_walking do
      assert_equal 1, places.holder_index.times_held(thing)
      places.note_block_self(HolderShelf.new(thing))

      assert_equal 2, places.holder_index.times_held(thing)
    end
  end

  # The Hash a line of per-frame code makes takes the place of the one it made before.
  def test_a_hash_made_again_at_one_path_moves_the_holder
    first = HolderThing.new(1)
    second = HolderThing.new(2)
    places = places_of(game_block(HolderShelf.new(first, second), nil))
    places.while_walking do
      places.note_made_hash({ at: first }, [:hash_made_on_line_3_column_4])
      assert_equal [2, 1], [first, second].map { |thing| places.holder_index.times_held(thing) }
      places.note_made_hash({ at: second }, [:hash_made_on_line_3_column_4])

      assert_equal [1, 2], [first, second].map { |thing| places.holder_index.times_held(thing) }
    end
  end

  # A once that is undone puts setup's parts back, and the holder it added is gone.
  def test_a_holder_that_is_put_back_is_no_longer_counted
    thing = HolderThing.new(1)
    shelf = HolderShelf.new(thing)
    places = places_of(game_block(shelf, nil))
    places.while_walking do
      before = places.reach([[shelf, [:shelf]]])
      VBlank::RubyCompiler::Places.set_field(shelf, :@second, thing)
      assert_equal 2, places.holder_index.times_held(thing)
      places.put_back(before)
      assert_equal 1, places.holder_index.times_held(thing)
    end
  end

  # Setup runs between two walks until the game block ends, so nothing is kept there.
  def test_between_walks_of_setup_each_question_walks_again
    thing = HolderThing.new(1)
    shelf = HolderShelf.new(thing)
    places = places_of(game_block(shelf, nil))

    assert_equal 1, places.holder_index.times_held(thing)
    VBlank::RubyCompiler::Places.set_field(shelf, :@second, thing)

    assert_equal 2, places.holder_index.times_held(thing)
  end

  # An object with no Kernel answers no question about what it holds, and a local that is one is
  # taken as one that may hold something.
  def test_an_object_with_no_kernel_is_taken_for_one_that_may_hold_something
    thing = HolderThing.new(1)
    places = places_of(game_block(BasicObject.new, thing))
    places.while_walking do
      assert_equal 1, places.holder_index.times_held(thing)
    end
  end

  # The fields that hold an Array, the nearest part's first.
  def test_the_fields_that_hold_an_array_are_listed_nearest_first
    table = [HolderThing.new(1)]
    far = HolderShelf.new(table)
    near = HolderShelf.new(far, table)
    places = places_of(game_block(near, nil))

    fields = places.holder_index.fields_holding(table).map { |held| [held.owner, held.field] }

    assert_equal [[near, :@second], [far, :@first]], fields
  end

  # One walk for the holders and one for the fields, however many Arrays of drawn things ask,
  # whether a line of the loop names them or none does.
  def test_the_walks_of_setup_do_not_grow_with_the_drawn_arrays
    two = walks_to_build do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      first = Array.new(capacity: 2)
      unnamed = Array.new(capacity: 2)
      unnamed << HolderDrop.new(8, 8, 1)
      game_loop do
        first << HolderDrop.new(10, 10, 1) if first.empty?
        first.each { |drop| drop.y += drop.speed }
      end
    end
    six = walks_to_build do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      first = Array.new(capacity: 2)
      second = Array.new(capacity: 2)
      third = Array.new(capacity: 2)
      unnamed = Array.new(capacity: 2)
      also_unnamed = Array.new(capacity: 2)
      last_unnamed = Array.new(capacity: 2)
      unnamed << HolderDrop.new(8, 8, 1)
      also_unnamed << HolderDrop.new(24, 8, 1)
      last_unnamed << HolderDrop.new(40, 8, 1)
      game_loop do
        first << HolderDrop.new(10, 10, 1) if first.empty?
        second << HolderDrop.new(30, 10, 1) if second.empty?
        third << HolderDrop.new(50, 10, 1) if third.empty?
        first.each { |drop| drop.y += drop.speed }
        second.each { |drop| drop.y += drop.speed }
        third.each { |drop| drop.y += drop.speed }
      end
    end

    assert_equal two, six, "a walk of setup's objects was made again for each drawn Array"
  end

  # Every drawn Array is checked, the ones asked after the first too.
  def test_a_thing_held_twice_is_refused_in_a_later_drawn_array
    refused("put in twice", "new on the line that adds it") do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      first = Array.new(capacity: 2)
      second = Array.new(capacity: 2)
      first << HolderDrop.new(8, 8, 1)
      second << HolderDrop.new(24, 8, 1)
      second << second[0]
      game_loop do
        first.each { |drop| drop.y += drop.speed }
        second.each { |drop| drop.y += drop.speed }
      end
    end
    refused("held by a local too", "new on the line that adds it") do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      first = Array.new(capacity: 2)
      second = Array.new(capacity: 2)
      first << HolderDrop.new(8, 8, 1)
      kept = HolderDrop.new(24, 8, 1)
      second << kept
      t = 0
      game_loop do
        first.each { |drop| drop.y += drop.speed }
        second.each { |drop| drop.y += drop.speed }
        t = kept.x
      end
    end
  end

  # An answer the build keeps in a field of the part that gave it holds things of its own, each
  # once: the refusal is for where they were made, not for a second holder they do not have. The
  # length of `second` asks who holds what after the walk of `first` and before the call.
  def test_a_kept_answer_of_new_drawn_things_is_not_refused_as_held_twice
    refused("holds things made before the game started", "the game did not make these") do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      first = Array.new(capacity: 2)
      first << HolderDrop.new(8, 8, 1)
      maker = HolderMaker.new
      second = Array.new(capacity: 2)
      second << HolderDrop.new(24, 8, 1)
      n = 0
      func(:tick) do
        first.each { |drop| drop.y += drop.speed }
        n = second.size
        n += maker.fresh.length
      end
      game_loop { call :tick }
    end
  end

  private

  # Places of the class +kind+ whose one root is the game block +block+.
  def places_of(block, kind = VBlank::RubyCompiler::Places)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    # A build gives its builder the binding of the game block; this game has none.
    def builder.setup_binding = nil
    places = kind.new(builder, Set.new)
    places.note_root(block)
    places
  end

  # How many walks of setup's objects the build of +game+ makes.
  def walks_to_build(&game)
    Ractor.current[:holder_walks] = 0
    trace = TracePoint.new(:call) do |point|
      next unless point.defined_class == VBlank::RubyCompiler::Places
      next unless point.method_id == :each_object_reached || point.method_id == :reach_uncached

      Ractor.current[:holder_walks] += 1
    end
    trace.enable(target_thread: Thread.current) { built_program(:compiled, &game) }
    walks = Ractor.current[:holder_walks]
    assert_operator walks, :>, 0, "the walks of setup's objects were not counted: was a method renamed?"
    walks
  end

  def game_block(shelf, other) = Object.new.instance_eval { binding }

  # A game block of +owner+ with one local, which holds +held+.
  def block_of(owner, held) = owner.instance_eval { binding }
end
