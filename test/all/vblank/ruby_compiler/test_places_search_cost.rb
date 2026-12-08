# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that holds a few objects, which a search through setup's objects looks at one by one.
class PlacesSearchShelf
  def initialize = @boxes = Array.new(40) { |at| [at, at * 2] }
  attr_reader :boxes
end

# A part that holds a chain of parts, each made by the one before it, as a room holds the things in it.
class PlacesChain
  def initialize(length)
    @value = 0
    @next = PlacesChain.new(length - 1) if length > 1
  end
  attr_accessor :value
  attr_reader :next
end

# A scene that holds a chain of its own parts and is given a total shared with every other scene.
class PlacesSceneRoom < VBlank::Scene
  def initialize(total)
    @total = total
    @chain = PlacesChain.new(4)
  end

  def update = @total.value += @chain.next.value
end

# What finding where setup's objects are costs the build (RubyCompiler::Places). A question about the locals of
# setup's blocks is answered in one pass over them, not one pass for each name.
class TestPlacesSearchCost < Minitest::Test
  include RubyAnswers

  def test_locals_are_asked_of_a_block_once_for_each_question_and_not_once_for_each_name
    asked = locals_asked do
      s1 = PlacesSearchShelf.new
      s2 = PlacesSearchShelf.new
      s3 = PlacesSearchShelf.new
      s4 = PlacesSearchShelf.new
      s5 = PlacesSearchShelf.new
      s6 = PlacesSearchShelf.new
      s7 = PlacesSearchShelf.new
      s8 = PlacesSearchShelf.new
      k = 0
      game_loop do
        k += s1.boxes.size + s2.boxes.size + s3.boxes.size + s4.boxes.size
        k += s5.boxes.size + s6.boxes.size + s7.boxes.size + s8.boxes.size
      end
    end

    assert_equal 0, asked, "the build asked a block whether it has a local #{asked} times, once for each name of every block"
  end

  # Which root made each object of setup is told by a lookup for each object, so the work grows with their number and
  # not with its square.
  def test_the_question_of_who_made_each_object_does_not_grow_with_the_square_of_their_number
    small = identity_tests_for do
      part :play
      chain = PlacesChain.new(100)
      k = 0
      game_loop do
        k += 1
        chain.next.value += 1
        start_over :play if k == 3
      end
    end
    large = identity_tests_for do
      part :play
      chain = PlacesChain.new(200)
      k = 0
      game_loop do
        k += 1
        chain.next.value += 1
        start_over :play if k == 3
      end
    end

    assert_operator large, :<, small * 3, "twice the objects took #{large} identity tests against #{small}"
  end

  # The search for what each scene owns asks about every object once for each walk, and a walk stops at a scene by one
  # lookup, so four times the scenes cost about four times the identity tests and not sixteen times.
  def test_the_search_for_what_each_scene_owns_does_not_grow_with_the_square_of_the_scenes
    small = identity_tests_for do
      total = PlacesChain.new(1)
      rooms = Array.new(10) { scene PlacesSceneRoom, total }
      game_loop { rooms.each { |room| room.update } }
    end
    large = identity_tests_for do
      total = PlacesChain.new(1)
      rooms = Array.new(40) { scene PlacesSceneRoom, total }
      game_loop { rooms.each { |room| room.update } }
    end

    assert_operator large, :<, small * 6, "four times the scenes took #{large} identity tests against #{small}"
  end

  private

  # The identity tests (`equal?`) the build of +game+ makes.
  def identity_tests_for(&game)
    Ractor.current[:places_identity_tests] = 0
    trace = TracePoint.new(:c_call) { |point| Ractor.current[:places_identity_tests] += 1 if point.method_id == :equal? }
    trace.enable(target_thread: Thread.current) { built_program(:compiled, &game) }
    Ractor.current[:places_identity_tests]
  end

  # The times a Binding is asked whether it has a local while +game+ is built.
  def locals_asked(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    # Kept in the Ractor's own storage: a build puts back the locals around the game's block, and a count kept in one
    # would read one build.
    Ractor.current[:places_search_asked] = 0
    trace = TracePoint.new(:c_call) { |point| Ractor.current[:places_search_asked] += 1 if point.defined_class == Binding && point.method_id == :local_variable_defined? }
    trace.enable(target_thread: Thread.current) { built.program }
    Ractor.current[:places_search_asked]
  end
end
