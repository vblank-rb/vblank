# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "prism"

# A part of a game's whose number a HUD shows, for the cases of a number read through a part.
# One console's line of a game's table, and the table.
AnswerCut = Data.define(:title, :balls)
AnswerCut::PLAIN = AnswerCut.new("SUPER", 1)
AnswerCut::ROWS = { gba: AnswerCut::PLAIN }.freeze

class AnswerReadingHud
  attr_reader :score

  def initialize
    @score = 0
    @lives = 9
  end

  def gain = @score += 1
  def lose = @lives -= 1
  def shown = @lives * 10
  def amount = shown - 5
  def counted = (@lives += 1) && @score
  def show(game) = game.draw_number(@score, 8, 8, :white)
  def show_given(game, number) = game.draw_number(number, 8, 8, :white)
  def show_score_of(game, hud) = game.draw_number(hud.score, 8, 8, :white)
  def show_twice(game) = [game.draw_number(@score, 8, 8, :white), game.draw_number(@score, 40, 8, :white)]
  LABEL = "HP"

  def label(game) = game.draw_text(LABEL, 8, 20, :white)
end

# A counter a game hands its scene classes.
AnswerClock = Struct.new(:tick)

# Scene classes whose `initialize` shows a number the game changes, each through another way of
# naming it.
class AnswerNumberScene < VBlank::Scene
  def initialize(clock)
    @clock = clock
    draw_number clock.tick, 8, 8, :white
  end

  def update = nil
end

class AnswerFieldScene < VBlank::Scene
  def initialize(clock)
    @clock = clock
    draw_number @clock.tick, 8, 8, :white
  end

  def update = nil
end

class AnswerWordsScene < VBlank::Scene
  def initialize(clock)
    draw_text "#{clock.tick}", 8, 8, :white
  end

  def update = nil
end

class AnswerOwnFieldScene < VBlank::Scene
  def initialize
    @tick = 0
    draw_number @tick, 8, 8, :white
  end

  def update = @tick += 1
end

class AnswerMarkScene < VBlank::Scene
  def initialize(clock, hero)
    mark over: hero, with: :tag, offset: [clock.tick, 0]
  end

  def update = nil
end

# A number the game keeps, shown by a helper of the scene's own, whose line is no line of
# `initialize`.
class AnswerHelperScene < VBlank::Scene
  def initialize(clock)
    show(clock)
  end

  def update = nil

  def show(clock) = draw_number(clock.tick, 8, 8, :white)
end

class AnswerTestedScene < VBlank::Scene
  def initialize(clock)
    draw_number 7, 8, 8, :white if clock.tick > 3
  end

  def update = nil
end

class AnswerLeftEarlyScene < VBlank::Scene
  def initialize(clock)
    return if clock.tick > 3

    draw_number 7, 8, 8, :white
  end

  def update = nil
end

# The number is under 3 as the game is built, so Ruby leaves before the line.
class AnswerNeverReachedScene < VBlank::Scene
  def initialize(clock)
    return unless clock.tick > 3

    draw_number clock.tick, 8, 8, :white
  end

  def update = nil
end

class AnswerLeftBlockScene < VBlank::Scene
  def initialize(clock)
    [1].each do
      next if clock.tick > 3

      draw_number clock.tick, 8, 8, :white
    end
  end

  def update = nil
end

class AnswerRateScene < VBlank::Scene
  def initialize(clock)
    image(:one, "#" => :red) { SharedConstants::SOLID_TILE }
    image(:two, "#" => :white) { SharedConstants::SOLID_TILE }
    sprite :coin, at: [8, 8], frames: %i[one two], rate: clock.tick
  end

  def update = nil
end

# A number shown from a block inside `initialize`, and one it is handed by a superclass.
class AnswerBlockScene < VBlank::Scene
  def initialize(clock)
    [8].each { draw_number clock.tick, 8, 8, :white }
  end

  def update = nil
end

class AnswerInheritedScene < AnswerNumberScene
  def initialize(clock)
    super
  end
end

# A number that is a local of `initialize` alone, and one the game never changes.
class AnswerFixedScene < VBlank::Scene
  def initialize(clock)
    lives = 3
    draw_number lives, 8, 8, :white
    draw_number clock.tick, 40, 8, :white
  end

  def update = nil
end

# What a game on either front end shows, pass by pass, for the cases of this file and of the Advance's own
# (test/console/gba/vblank/ruby_compiler/test_reading_verbs_on_the_advance.rb).
# Holds an Array for a scene class to show an item of.
class AnswerHeld
  attr_reader :items

  def initialize = @items = [0, 0]

  def bump = @items[1] += 1
end

class AnswerArrayScene < VBlank::Scene
  def initialize
    @counts = [0, 0]
    draw_number @counts[1], 8, 8, :white
  end

  def update = @counts[1] += 1
end

class AnswerLocalArrayScene < VBlank::Scene
  def initialize
    counts = [0, 0]
    @counts = counts
    draw_number counts[1], 8, 8, :white
  end

  def update = @counts[1] += 1
end

class AnswerHeldArrayScene < VBlank::Scene
  def initialize
    @held = AnswerHeld.new
    draw_number @held.items[1], 8, 8, :white
  end

  def update = @held.bump
end

# An object that shows its own number while the scene that makes it has no hold of it yet.
class AnswerShower
  def initialize(scene)
    @items = [0, 0]
    scene.draw_number @items[1], 8, 8, :white
  end

  def bump = @items[1] += 1
end

class AnswerShowerScene < VBlank::Scene
  def initialize
    @shower = AnswerShower.new(self)
  end

  def update = @shower.bump
end

# An object the scene holds, whose own method shows its number.
class AnswerShowsLater
  def initialize = @items = [0, 0]

  def show(scene) = scene.draw_number(@items[1], 8, 8, :white)

  def bump = @items[1] += 1
end

class AnswerShowsLaterScene < VBlank::Scene
  def initialize
    @shower = AnswerShowsLater.new
    @shower.show(self)
  end

  def update = @shower.bump
end

class AnswerOwnMethodArrayScene < VBlank::Scene
  def initialize
    @counts = [0, 0]
    show
  end

  def update = @counts[1] += 1

  def show = draw_number(@counts[1], 8, 8, :white)
end

# A local that nothing holds as its item is shown, and the scene holds after.
class AnswerLateHeldScene < VBlank::Scene
  def initialize
    counts = [0, 0]
    draw_number counts[1], 8, 8, :white
    @counts = counts
  end

  def update = @counts[1] += 1
end

ANSWER_WORDS = %w[ONE TWO].freeze

# A scene that shows a field of a Struct it made in `initialize`, which `update` changes.
AnswerStats = Struct.new(:score)

class AnswerStructScene < VBlank::Scene
  def initialize
    @stats = AnswerStats.new(0)
    draw_number @stats.score, 8, 8, :white
  end

  def update
    @stats.score += 1
  end
end

class AnswerStructsScene < VBlank::Scene
  def initialize
    @all = [AnswerStats.new(0), AnswerStats.new(0)]
    draw_number @all[1].score, 8, 8, :white
  end

  def update
    @all[1].score += 1
  end
end

# A scene that shows each number of an Array of its own, which `update` changes.
class AnswerEachScoreScene < VBlank::Scene
  def initialize
    @scores = [0, 0]
    @scores.each_with_index { |score, i| draw_number score, 8, 8 + (i * 8), :white }
  end

  def update
    @scores[0] += 1
  end
end

# A scene that shows its number only where it is handed a counter, which it always is.
class AnswerGuardedScene < VBlank::Scene
  def initialize(clock)
    return unless clock

    draw_number clock.tick, 8, 8, :white
  end

  def update = nil
end

# Words a method of a scene class is handed a number for.
class AnswerNumberWordsScene < VBlank::Scene
  def initialize(clock) = show(clock.tick)

  def show(number) = draw_text("S #{number}", 8, 8, :white)

  def update = nil
end

module AnswerWordsHelp
  def self.label(game, words) = game.draw_text(words, 8, 8, :white)
end

# A boat whose `x` play moves and whose `big` it never writes.
AnswerBoat = Struct.new(:big, :x)

# The same boat as a class of the game's.
class AnswerDinghy
  attr_reader :big
  attr_accessor :x

  def initialize(big, x)
    @big = big
    @x = x
  end
end

# A part with an Array, whose items play changes.
AnswerCrate = Struct.new(:path)

# Parts and a number that play changes, for the tests in `initialize` that read a block's local.
class AnswerHarbor < VBlank::Scene
  WORDS = %w[ONE TWO THREE].freeze
  SPOTS = [AnswerBoat.new(true, 0), AnswerBoat.new(false, 9)].freeze
  KEYS = { a: "JUMP", b: "RUN" }.freeze

  def update
    @level += 1 if pressed(:right) && @level < 2
    @boats.first.x += 1
    @rows.first.first.x += 1
    @dinghies.first.x += 1
    @crate.path[0] += 1
    @open = !@open
    @mode = @mode == :calm ? :rough : :calm
  end

  private

  def moor
    @level = 1
    @open = false
    @mode = :calm
    @boats = [AnswerBoat.new(true, 0), AnswerBoat.new(false, 0)]
    @rows = [[AnswerBoat.new(true, 0)], [AnswerBoat.new(false, 0)]]
    @dinghies = [AnswerDinghy.new(true, 0), AnswerDinghy.new(false, 0)]
    @crate = AnswerCrate.new([1, 2, 3])
  end
end

# Each of these draws under a test whose answer play changes.
class AnswerHarborByField < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index { |word, level| draw_text word, 8, 8, :white if @level == level }
  end
end

class AnswerHarborByNext < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index do |word, level|
      next unless level == @level

      draw_text word, 8, 8, :white
    end
  end
end

class AnswerHarborByPartField < AnswerHarbor
  def initialize
    moor
    @boats.each_with_index { |boat, at| draw_text "HI", 8, at * 16, :white if boat.x > 3 }
  end
end

class AnswerHarborByRow < AnswerHarbor
  def initialize
    moor
    @rows.each_with_index { |row, at| row.each { |boat| draw_text "HI", 8, at * 16, :white if boat.x > 3 } }
  end
end

class AnswerHarborByPair < AnswerHarbor
  def initialize
    moor
    [[@boats.first, 8]].each { |boat, at| draw_text "HI", at, 8, :white if boat.x > 3 }
  end
end

class AnswerHarborByReader < AnswerHarbor
  def initialize
    moor
    @dinghies.each_with_index { |dinghy, at| draw_text "HI", 8, at * 16, :white if dinghy.x > 3 }
  end
end

class AnswerHarborByFlag < AnswerHarbor
  def initialize
    moor
    WORDS.each { |word| draw_text word, 8, 8, :white if @open }
  end
end

class AnswerHarborByName < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index { |word, at| draw_text word, 8, at * 8, :white if @mode == :calm || at > 1 }
  end
end

class AnswerHarborByNameSetInBlock < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index do |word, at|
      lit = at == @level
      draw_text word, 8, 8, :white if lit
    end
  end
end

class AnswerHarborByCount < AnswerHarbor
  def initialize
    moor
    [@crate].each { |crate| draw_text "P", 8, 8, :white if crate.path.size > 3 }
  end

  def update
    super
    @crate.path << 1 if @level < 2 && @crate.path.size < 5
  end
end

# Each of these draws under a test whose answer play never changes, though play changes other
# fields of the same objects, and fields of the same names on other objects. A name set before
# a block from a number play changes is a copy, and a count of items that play changes is not
# changed by it.
class AnswerHarborFixed < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index { |word, level| draw_text word, 8, level * 8, :white if level == 1 || word.length > 3 }
    WORDS.each_with_index { |word, level| draw_text word, 56, level * 8, :white if word.size > 3 }
    SPOTS.each_with_index { |spot, at| draw_text "S", 104, at * 8, :white if spot.x < 5 }
    @boats.each_with_index { |boat, at| draw_text "B", 136, at * 8, :white if boat.big }
    @dinghies.each_with_index { |dinghy, at| draw_text "B", 168, at * 8, :white unless dinghy.big }
    @rows.each_with_index { |row, at| row.each { |boat| draw_text "B", 200, at * 8, :white if boat.big } }
    KEYS.each { |key, _word| draw_text "J", 8, 64, :white if key == :a }
    %i[x big].each_with_index { |kind, at| draw_text "K", 56, 64 + (at * 8), :white if kind == :x }
    3.times { |at| draw_text "A", 104, 64 + (at * 8), :white if WORDS.any? { |word| word.length > at + 3 } }
    [[@boats.first, 8]].each { |boat, _| draw_text "O", 136, 64, :white if boat.big }
    2.times { |at| draw_text "I", 168, 64 + (at * 8), :white if @boats[at].big }
    start = @level
    2.times { |at| draw_text "C", 8, 40 + (at * 8), :white if at < start }
    @start = @level
    2.times { |at| draw_text "V", 40, 40 + (at * 8), :white if at < @start }
    total = @level
    2.times do |at|
      draw_text "R", 72, 40 + (at * 8), :white if total + at < 10
      total += 8
    end
    [@crate].each { |crate| 3.times { |at| draw_text "P", 104, 40 + (at * 8), :white if crate.path.size > at + 1 } }
    [@crate].each { |crate| draw_text "E", 136, 40, :white unless crate.path.empty? }
  end
end

# The same tests with no names between the bars, `it` and `_1`: these draw under answers that
# play never changes.
class AnswerHarborImplicitFixed < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index { draw_text _1, 8, _2 * 8, :white if _2 == 1 || _1.size > 3 }
    [1, 2].each { draw_number it, 56, it * 8, :white }
    @boats.each_with_index { draw_text "B", 104, _2 * 8, :white if _1.big }
    SPOTS.each { draw_text "S", 136, it.x * 8, :white if it.x < 5 }
    [[@boats.first, 8]].each { draw_text "O", 168, _2, :white if _1.big }
    [1, 2].each do
      tripled = it * 3
      draw_number tripled, 200, it * 8, :white
    end
    ["AB"].each { draw_text it, 8, 40, :white }
  end
end

class AnswerHarborByItField < AnswerHarbor
  def initialize
    moor
    @boats.each { draw_text "HI", 8, 8, :white if it.x > 3 }
  end
end

class AnswerHarborByNumberedField < AnswerHarbor
  def initialize
    moor
    [[@boats.first, 8]].each { draw_text "HI", _2, 8, :white if _1.x > 3 }
  end
end

class AnswerHarborByNumberedIndex < AnswerHarbor
  def initialize
    moor
    WORDS.each_with_index { draw_text _1, 8, 8, :white if _2 == @level }
  end
end

class AnswerHarborChangingItsWord < AnswerHarbor
  def initialize
    moor
    [+"AB"].each do
      it << "C"
      draw_text it, 8, 8, :white
    end
  end
end

module ReadingVerbsPictures
  include SharedConstants

  PASSES = 12

  # Where the HUD's number is drawn, and where a see-through layer is seen over red.
  NUMBER_AREA = [8, 8, 24, 8].freeze
  LAYER_AREA = [8, 8, 1, 1].freeze

  # What the screen holds in +area+ ([x, y, width, height]) as each pass of +game+, built +front_end+, ends.
  private def pictures(front_end, area, &game)
    x, y, width, height = area
    seen = []
    player = game_player
    player.each_vblank { seen << Array.new(height) { |row| Array.new(width) { |column| player.screen.pixel(x + column, y + row) } } }
    player.run(built_program(front_end, &game), frames: PASSES)
    seen
  end

  # +game+ shows on the compiler, pass by pass, what +answer+ shows (the same screen as a plain number), and what it
  # shows changes where +changes+, or stays as it starts where it is false (nil asks neither).
  private def shows_alike(area, answer, game, changes: true)
    expected = pictures(:compiled, area, &answer)
    assert_operator expected.uniq.size, :>, 1, "the answer must change as the game plays" if changes
    # The first passes are before the console draws anything.
    assert_equal 1, expected.drop(2).uniq.size, "the answer must stay as it starts" if changes == false
    got = pictures(:compiled, area, &game)
    differs = expected.each_index.find { |at| expected[at] != got[at] }
    assert_nil differs, "built on the compiler, the game shows otherwise from pass #{differs}"
  end

  # A red floor in +game+, under a layer :glass the game makes see-through over it, its tiles white. Public: a game
  # block calls it.
  def scenery(game)
    game.instance_eval do
      screen :tiled
      image(:back, "#" => :red) { SOLID_TILE }
      image(:front, "#" => :white) { SOLID_TILE }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
    end
  end

  PANE = Array.new(20) { "#" * 30 }.freeze
end

# A number setup hands a verb that goes on showing it (RubyCompiler::ReadingVerbs): on the compiler it follows the
# place the game changes, as today's front end does, or the build is refused naming the line. Today's front end on
# the interpreter is the answer, since Ruby has no verb that goes on reading.
# A constant of a game's own that is Ruby's Array, for a path to it that holds more than constants.
class AliasedArrayPath
  Alias = ::Array
end

class TestReadingVerbs < Minitest::Test
  include RubyAnswers
  include ReadingVerbsPictures

  READING = VBlank::RubyCompiler::ReadingVerbs

  # --- every one is on the list ---

  def test_each_declaration_that_holds_a_number_read_every_frame_is_on_the_list
    kinds = VBlank::IR::Nodes.constants.map { |name| VBlank::IR::Nodes.const_get(name) }.grep(Class).select do |kind|
      kind.respond_to?(:role) && kind.role == :declaration && kind.tags.value?(:value)
    end

    assert_equal READING::KEPT_KINDS.sort, kinds.map(&:kind).sort, "say in ReadingVerbs which verbs hand a game's number to it"
  end

  def test_each_method_that_records_a_number_read_every_frame_is_on_the_list
    assert_equal READING::RECORDERS.keys.sort, recorders.sort, "say in ReadingVerbs::RECORDERS which verbs reach it"
    verbs = READING::RECORDERS.values.grep(Array).flatten.uniq

    assert_equal READING::ARGUMENTS.keys.sort, verbs.sort, "ARGUMENTS and RECORDERS name the same verbs"
    READING::RECORDERS.values.grep(READING::ReadOnce).each do |read_once|
      assert_includes TestReadingVerbs.public_instance_methods, read_once.shown_by, "show with a test that it reads its number once"
    end
  end

  def test_a_sprite_of_clips_reads_its_start_once
    file = VBlank.root.join("test/fixtures/aseprite/hero.json").to_s
    game = proc do
      screen :tiled
      across = 8
      sprite :hero, at: [across, 8], from_aseprite: file
      game_loop { across += 4 }
    end
    shows_alike([0, 0, 64, 24], game, game, changes: nil)
  end

  def test_a_pools_pictures_are_no_verb_setup_calls
    verbs = VBlank::RubyCompiler::BlockTakers::VERB_MODULES.flat_map(&:public_instance_methods)

    refute_includes verbs, :drawn_as, "a pool's pictures are written in its Struct"
    assert_includes VBlank::DSL::StructSettings::Macros.private_instance_methods, :drawn_as
  end

  def test_the_lists_stepped_every_frame_are_on_the_list
    stepping = builder_methods.find { |method| method.name == :finalize_animation_steps }

    assert_equal READING::FRAME_LISTS.sort, lists_stepped(stepping).sort
  end

  # The builder's methods, from its files' trees.
  private def builder_methods
    files = [VBlank.root.join("lib/vblank/builder.rb"), *Dir[VBlank.root.join("lib/vblank/builder/*.rb")]]
    files.flat_map { |file| nodes_of(Prism.parse_file(file.to_s).value).grep(Prism::DefNode) }
  end

  # The builder's methods that build one of KEPT_KINDS, by a constructor of IR::Build or by itself, or add to one of
  # FRAME_LISTS.
  private def recorders
    constructors = kept_kind_builders(Prism.parse_file(VBlank.root.join("lib/vblank/ir/build.rb").to_s).value.then { |tree| nodes_of(tree) }
                                        .grep(Prism::DefNode)).map(&:name)
    kept_kind_builders(builder_methods).map(&:name) | builder_methods.select do |method|
      nodes_of(method).grep(Prism::CallNode).any? do |call|
        (call.receiver&.slice == "Build" && constructors.include?(call.name)) ||
          (call.name == :<< && call.receiver.is_a?(Prism::InstanceVariableReadNode) && READING::FRAME_LISTS.include?(call.receiver.name))
      end
    end.map(&:name)
  end

  # Those of +methods+ that call `Nodes.build` with one of KEPT_KINDS.
  private def kept_kind_builders(methods)
    methods.select do |method|
      nodes_of(method).grep(Prism::CallNode).any? do |call|
        first = call.arguments&.arguments&.first
        call.name == :build && call.receiver&.slice&.end_with?("Nodes") && first.is_a?(Prism::SymbolNode) &&
          READING::KEPT_KINDS.include?(first.unescaped.to_sym)
      end
    end
  end

  # The lists +node+ makes the steps of each frame from: those it maps each item of.
  private def lists_stepped(node)
    nodes_of(node).grep(Prism::CallNode).select { |call| call.name == :flat_map && call.receiver.is_a?(Prism::InstanceVariableReadNode) }
                  .map { |call| call.receiver.name }.uniq
  end

  private def nodes_of(node) = [node, *node.compact_child_nodes.flat_map { |child| nodes_of(child) }]

  # --- what follows the number ---

  def test_a_number_drawn_above_game_loop_follows_the_score
    game = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, game, game)
  end

  # The answer is the picture the score makes. Today's front end shows a part's first value for ever, which is its own
  # fault: the line means to follow the number.
  def test_a_number_read_through_a_part_follows_it
    answer = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      @hud = AnswerReadingHud.new
      draw_number @hud.score, 8, 8, :white
      game_loop { @hud.gain }
    end)
  end

  # The answer is the picture the score makes. Today's front end shows a Struct's first value for ever, which is its own
  # fault: the line means to follow the number.
  def test_a_number_held_by_a_struct_follows_it
    answer = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 2 }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      held = Struct.new(:score).new(0)
      draw_number held.score, 8, 8, :white
      game_loop { held.score += 2 }
    end)
  end

  def test_a_number_of_a_part_a_hash_holds_follows_it
    answer = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      parts = { hud: AnswerReadingHud.new }
      draw_number parts[:hud].score, 8, 8, :white
      game_loop { parts[:hud].gain }
    end)
  end

  # Today's front end follows the number a test picks; the compiler records the test as steps run where the line is.
  def test_a_number_picked_by_a_test_the_game_changes_is_refused
    refused("flag == 0 ? low : high", /given a number that the game works out in steps/, on: :compiled) do
      screen :tiled
      flag = 0
      low = 1
      high = 7
      draw_number(flag == 0 ? low : high, 8, 8, :white)
      game_loop { flag = 1 - flag }
    end
  end

  def test_a_colour_picked_by_tests_the_game_changes_follows_them
    game = proc do
      screen :tiled
      lit = 0
      on = 1
      draw_text "AB", 8, 8, %i[white red], showing: lit == 1 && on == 1
      game_loop { lit = 1 - lit }
    end
    shows_alike(NUMBER_AREA, game, game)
  end

  # The answer is the picture the score makes. Today's front end shows these first values for ever, which is its own
  # fault: the line means to follow the number.
  def test_a_number_through_an_instance_variable_a_reader_or_a_second_name_follows_it
    answer = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      @score = 0
      draw_number @score, 8, 8, :white
      game_loop { @score += 1 }
    end)
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      held = [0]
      draw_number held[0], 8, 8, :white
      again = held
      game_loop { again[0] += 1 }
    end)
  end

  def test_numbers_a_block_of_setup_hands_that_never_change_are_shown
    game = proc do
      screen :tiled
      shown = 0
      [3, 4].each_with_index { |number, at| draw_number number, 8 + (at * 24), 8, :white }
      2.times { |at| draw_number at * 3, 8 + (at * 24), 20, :white }
      (0...2).each { |at| draw_number at + 5, 56 + (at * 24), 8, :white }
      1.upto(2) { |at| draw_number at, 56 + (at * 24), 20, :white }
      [[7]].each { |row| row.each { |number| draw_number number, 104, 8, :white } }
      game_loop { shown += 1 }
    end
    shows_alike([8, 8, 120, 20], game, game, changes: false)
  end

  def test_a_number_a_method_setup_calls_gives_that_never_changes_is_shown
    game = proc do
      screen :tiled
      shown = 0
      hud = AnswerReadingHud.new
      hud.show(self)
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_a_mark_follows_its_offset
    game = proc do
      screen :tiled
      image(:hero, "#" => :red) { SOLID_TILE }
      image(:tag, "#" => :white) { SOLID_TILE }
      hero = sprite :hero, at: [40, 40]
      across = 0
      mark over: hero, with: :tag, offset: [across, 0]
      game_loop { across += 2 }
    end
    shows_alike([36, 32, 40, 8], game, game)
  end

  def test_a_pair_of_colours_follows_its_test
    game = proc do
      screen :tiled
      lit = 0
      draw_text "AB", 8, 8, %i[white red], showing: lit == 1
      game_loop { lit = 1 - lit }
    end
    shows_alike(NUMBER_AREA, game, game)
  end

  # --- in a scene class's `initialize` ---

  def test_an_item_of_an_array_a_scene_class_makes_and_shows_in_initialize_follows_it
    answer = proc do
      screen :tiled
      counts = [0, 0]
      # Drawn above game_loop, as setup: a scene class draws in `initialize`, and setup words follow
      # the game. A line of a `scene` block shows what was so on that line, so it is not the answer.
      draw_number counts[1], 8, 8, :white
      scene(:title) { counts[1] += 1 }
      mode = :title
      game_loop { call mode }
    end
    [AnswerArrayScene, AnswerLocalArrayScene, AnswerHeldArrayScene].each do |scene_class|
      shows_as_a_scene_block_does(NUMBER_AREA, answer, proc do
        screen :tiled
        title = scene scene_class
        game_loop { title.update }
      end)
    end
  end

  def test_an_item_a_method_shows_while_initialize_runs_is_refused
    [AnswerShowsLaterScene, AnswerOwnMethodArrayScene].each do |scene_class|
      refused(scene_class.name, /method that setup calls.*write `draw_number` as a line of `initialize`/m) do
        screen :tiled
        title = scene scene_class
        game_loop { title.update }
      end
    end
  end

  def test_an_item_a_scene_class_cannot_follow_is_refused
    [AnswerShowerScene, AnswerLateHeldScene].each do |scene_class|
      refused(scene_class.name, /`draw_number` given a number that the game changes, where the compiler cannot follow it/) do
        screen :tiled
        title = scene scene_class
        game_loop { title.update }
      end
    end
  end

  # A test in `initialize` that reads a block's local can still read what play changes, beside the
  # local or through a field of it.
  def test_a_test_of_a_block_s_local_and_something_play_changes_is_refused
    words = /`draw_text` under a test of a number that the game changes, in `initialize`/
    [AnswerHarborByField, AnswerHarborByNext, AnswerHarborByPartField, AnswerHarborByRow, AnswerHarborByPair,
     AnswerHarborByReader, AnswerHarborByFlag, AnswerHarborByName, AnswerHarborByNameSetInBlock,
     AnswerHarborByCount].each do |scene_class|
      refused(scene_class.name, words) do
        screen :tiled
        harbor = scene scene_class
        game_loop { harbor.update }
      end
    end
  end

  def test_a_test_of_a_block_s_local_that_play_cannot_change_builds
    answer = proc do
      screen :tiled
      draw_text "TWO", 8, 8, :white
      draw_text "THREE", 8, 16, :white
      draw_text "THREE", 56, 16, :white
      draw_text "S", 104, 0, :white
      draw_text "B", 136, 0, :white
      draw_text "B", 168, 8, :white
      draw_text "B", 200, 0, :white
      draw_text "J", 8, 64, :white
      draw_text "K", 56, 64, :white
      draw_text "A", 104, 64, :white
      draw_text "A", 104, 72, :white
      draw_text "O", 136, 64, :white
      draw_text "I", 168, 64, :white
      draw_text "C", 8, 40, :white
      draw_text "V", 40, 40, :white
      draw_text "R", 72, 40, :white
      draw_text "P", 104, 40, :white
      draw_text "P", 104, 48, :white
      draw_text "E", 136, 40, :white
      game_loop {}
    end
    game = proc do
      screen :tiled
      harbor = scene AnswerHarborFixed
      game_loop { harbor.update }
    end
    # From the third pass: a scene class shows its HUD one pass after the game block does.
    area = [8, 8, 232, 72]
    assert_equal pictures(:compiled, area, &answer).drop(2), pictures(:compiled, area, &game).drop(2)
  end

  def test_it_and_numbered_names_are_a_block_s_own_names
    answer = proc do
      screen :tiled
      draw_text "TWO", 8, 8, :white
      draw_text "THREE", 8, 16, :white
      draw_number 1, 56, 8, :white
      draw_number 2, 56, 16, :white
      draw_text "B", 104, 0, :white
      draw_text "S", 136, 0, :white
      draw_text "O", 168, 8, :white
      draw_number 3, 200, 8, :white
      draw_number 6, 200, 16, :white
      draw_text "AB", 8, 40, :white
      game_loop {}
    end
    game = proc do
      screen :tiled
      harbor = scene AnswerHarborImplicitFixed
      game_loop { harbor.update }
    end
    area = [8, 0, 232, 56]
    assert_equal pictures(:compiled, area, &answer).drop(2), pictures(:compiled, area, &game).drop(2)

    words = /`draw_text` under a test of a number that the game changes, in `initialize`/
    [AnswerHarborByItField, AnswerHarborByNumberedField, AnswerHarborByNumberedIndex].each do |scene_class|
      refused(scene_class.name, words) do
        screen :tiled
        harbor = scene scene_class
        game_loop { harbor.update }
      end
    end
    changed = proc do
      screen :tiled
      draw_text "ABC", 8, 8, :white
      game_loop {}
    end
    through_it = proc do
      screen :tiled
      harbor = scene AnswerHarborChangingItsWord
      game_loop { harbor.update }
    end
    assert_equal pictures(:compiled, [8, 8, 40, 8], &changed).drop(2), pictures(:compiled, [8, 8, 40, 8], &through_it).drop(2)
  end

  def test_a_number_read_again_that_can_be_nil_is_refused
    words = ->(verb, written) { /`#{verb}` given `#{Regexp.escape(written)}`, which can be nil,/ }
    refused("a HUD number", words.call("draw_number", "a")) do
      screen :tiled
      n = 0
      a = 0
      draw_number a, 8, 8, :white
      game_loop do
        n += 1
        a = n.odd? ? n : nil
      end
    end
    refused("a fraction that can be nil", words.call("draw_number", "a")) do
      screen :tiled
      n = 0
      a = 1
      draw_number a, 8, 8, :white
      game_loop do
        n += 1
        a = 1.5 if n == 4
        a = nil if n == 7
      end
    end
    refused("a field that can be nil", words.call("draw_number", "p.x")) do
      screen :tiled
      n = 0
      p = AnswerBoat.new(true, 1)
      draw_number p.x, 8, 8, :white if p.x
      game_loop do
        n += 1
        p.x = n.odd? ? n : nil
      end
    end
    refused("a number picking a colour", words.call("draw_text", "a")) do
      screen :tiled
      n = 0
      a = 0
      draw_text "HI", 8, 8, [:white, :red], showing: a
      game_loop do
        n += 1
        a = n.odd? ? n : nil
      end
    end
    refused("a layer's amount", words.call("layer", "a")) do
      screen :tiled
      layers :fog
      image :dot, "#" => :white do
        "########\n########\n########\n########\n########\n########\n########\n########"
      end
      n = 0
      a = 0
      layer(:fog, transparency: a) { sprite :dot, at: [8, 8] }
      game_loop do
        n += 1
        a = n.odd? ? n : nil
      end
    end
    refused("an item of an Array written on the line", words.call("mark", "a")) do
      screen :tiled
      image :dot, "#" => :white do
        "########\n########\n########\n########\n########\n########\n########\n########"
      end
      n = 0
      a = 0
      box = sprite :box, at: [8, 8], image: :dot
      other = sprite :other, at: [20, 8], image: :dot
      mark box, offset: [0, a], over: other, with: :white
      game_loop do
        n += 1
        a = n.odd? ? n : nil
      end
    end
  end

  # What the refusal says to do: a second name that always holds a number.
  def test_a_second_name_that_holds_a_number_shows_what_a_nil_one_cannot
    answer = proc do
      screen :tiled
      n = 0
      shown = 0
      draw_number shown, 8, 8, :white
      game_loop do
        n += 1
        shown = n.odd? ? n : 0
      end
    end
    game = proc do
      screen :tiled
      n = 0
      a = 0
      shown = 0
      draw_number shown, 8, 8, :white
      game_loop do
        n += 1
        a = n.odd? ? n : nil
        shown = a || 0
      end
    end
    shows_alike([8, 8, 24, 8], answer, game)
  end

  # `showing:` asks a test, and nil is false in one, as in Ruby.
  def test_a_flag_that_can_be_nil_picks_a_colour
    answer = proc do
      screen :tiled
      n = 0
      a = false
      draw_text "HI", 8, 8, [:white, :red], showing: a
      game_loop do
        n += 1
        a = n.odd?
      end
    end
    game = proc do
      screen :tiled
      n = 0
      a = false
      draw_text "HI", 8, 8, [:white, :red], showing: a
      game_loop do
        n += 1
        a = n.odd? ? true : nil
      end
    end
    shows_alike([8, 8, 16, 8], answer, game)
  end

  def test_a_scene_that_shows_its_own_number_can_be_started_over
    answer = proc do
      screen :tiled
      tick = 0
      count = 0
      # Drawn above game_loop, as setup: a scene class draws in `initialize`, and setup words follow
      # the game. A line of a `scene` block shows what was so on that line, so it is not the answer.
      draw_number count, 8, 8, :white
      scene(:title) { count += 1 }
      mode = :title
      game_loop do
        tick += 1
        call mode
        count = 0 if tick == 4
      end
    end
    [AnswerOwnFieldScene, AnswerArrayScene, AnswerHeldArrayScene].each do |scene_class|
      shows_as_a_scene_block_does(NUMBER_AREA, answer, proc do
        screen :tiled
        tick = 0
        title = scene scene_class
        game_loop do
          tick += 1
          title.update
          start_over title if tick == 4
        end
      end)
    end
  end

  def test_a_scene_that_shows_its_own_number_can_be_kept_in_a_save
    answer = proc do
      screen :tiled
      tick = 0
      count = 0
      kept = 0
      # Drawn above game_loop, as setup: a scene class draws in `initialize`, and setup words follow
      # the game. A line of a `scene` block shows what was so on that line, so it is not the answer.
      draw_number count, 8, 8, :white
      scene(:title) { count += 1 }
      mode = :title
      game_loop do
        tick += 1
        call mode
        kept = count if tick == 3
        count = kept if tick == 6
      end
    end
    shows_as_a_scene_block_does(NUMBER_AREA, answer, proc do
      screen :tiled
      tick = 0
      title = scene AnswerOwnFieldScene
      files = save_data(:game) { keep part: title }
      game_loop do
        tick += 1
        title.update
        files[0].save if tick == 3
        files[0].load if tick == 6
      end
    end)
  end

  # A method's parameter holds the number it was handed, which the game does not change.
  def test_words_a_method_makes_from_a_number_handed_to_it_show_as_ruby_holds_them
    answer = proc do
      screen :tiled
      draw_text "S 0", 8, 8, :white
      game_loop {}
    end
    game = proc do
      screen :tiled
      clock = AnswerClock.new(0)
      title = scene AnswerNumberWordsScene, clock
      game_loop do
        clock.tick += 1
        title.update
      end
    end
    assert_equal pictures(:compiled, [8, 8, 40, 8], &answer).drop(2), pictures(:compiled, [8, 8, 40, 8], &game).drop(2)
  end

  # Words that a method or a block of setup writes from what it is handed are drawn as Ruby holds
  # them, whether or not the game changes what was handed.
  def test_words_made_of_what_a_method_or_a_block_is_handed_show_as_ruby_holds_them
    answer = proc do
      screen :tiled
      ["P 1", "P 2", "P 3", "SWORD 40", "SWORD 40", "BOW 25", "S 0", "HP 3", "L 0"].each_with_index do |words, at|
        draw_text words, 8, at * 8, :white
      end
      game_loop {}
    end
    game = proc do
      screen :tiled
      score = 0
      hp = 3
      def label(number, row) = draw_text("P #{number}", 8, row, :white)
      def item(name, price, row) = draw_text("#{name} #{price}", 8, row, :white)
      label(1, 0)
      2.times { |i| label(i + 2, 8 + (i * 8)) }
      item("SWORD", 40, 24)
      { "SWORD" => 40, "BOW" => 25 }.each_with_index { |(name, price), i| draw_text "#{name} #{price}", 8, 32 + (i * 8), :white }
      item("S", score, 48)
      item("HP", hp, 56)
      [score].each { |n| draw_text "L #{n}", 8, 64, :white }
      game_loop do
        score += 1
        hp -= 1
      end
    end
    assert_equal pictures(:compiled, [8, 0, 80, 72], &answer).drop(2), pictures(:compiled, [8, 0, 80, 72], &game).drop(2)
  end

  def test_words_a_block_of_setup_makes_from_a_changing_number_in_the_call_are_refused
    refused("a block of setup", /`draw_text` given words that read `score`, which the game changes/, on: :compiled) do
      screen :tiled
      score = 0
      2.times { |i| draw_text "N#{score + i}", 8, 8 + (i * 8), :white }
      game_loop { score += 1 }
    end
  end

  # A block of setup is handed one number each time it runs, so a number of an Array the game
  # changes is refused there, in a scene's `initialize` as in the game block.
  def test_a_block_of_a_scene_class_over_an_array_the_game_changes_is_refused
    refused("each_with_index over a field", /`draw_number` given a local of a block inside setup/, on: :compiled) do
      screen :tiled
      title = scene AnswerEachScoreScene
      game_loop { title.update }
    end
  end

  # A scene's `initialize` makes the Struct it shows, so `start_over` puts its field back.
  def test_a_field_of_a_struct_a_scene_class_makes_is_shown_and_started_over
    shows_started_over(AnswerStructScene)
    shows_started_over(AnswerStructsScene)
  end

  private def shows_started_over(scene_class)
    answer = proc do
      screen :tiled
      part :play
      tick = 0
      scene(:title) { draw_number tick, 8, 8, :white }
      mode = :title
      part :other
      frames = 0
      game_loop do
        tick += 1
        frames += 1
        start_over :play if frames == 6
        call mode
      end
    end
    shows_as_a_scene_block_does(NUMBER_AREA, answer, proc do
      screen :tiled
      part :play
      title = scene scene_class
      part :other
      frames = 0
      game_loop do
        title.update
        frames += 1
        start_over :play if frames == 6
      end
    end)
  end

  # A counter is an object, which is never nil, so the line after the test is shown.
  def test_a_line_after_a_test_of_an_object_is_shown
    shows_the_clock(AnswerGuardedScene)
  end

  # +game+ shows what +answer+ shows, the same HUD declared in a `scene` block or above
  # game_loop, and it changes. From the third pass: a scene class shows its HUD one pass after
  # a `scene` block does.
  private def shows_as_a_scene_block_does(area, answer, game)
    expected = pictures(:compiled, area, &answer).drop(2)
    assert_operator expected.uniq.size, :>, 1, "the answer must change as the game plays"
    assert_equal expected, pictures(:compiled, area, &game).drop(2)
  end

  private def shows_the_clock(scene_class, step: 1)
    answer = proc do
      screen :tiled
      tick = 0
      scene(:title) { draw_number tick, 8, 8, :white }
      mode = :title
      game_loop do
        tick += step
        call mode
      end
    end
    shows_as_a_scene_block_does(NUMBER_AREA, answer, proc do
      screen :tiled
      clock = AnswerClock.new(0)
      title = scene scene_class, clock
      game_loop do
        clock.tick += step
        title.update
      end
    end)
  end

  def test_a_number_a_scene_class_shows_in_initialize_follows_it
    shows_the_clock(AnswerNumberScene)
    shows_the_clock(AnswerFieldScene, step: 2)
  end

  def test_words_a_scene_class_shows_in_initialize_follow_their_number
    shows_the_clock(AnswerWordsScene)
  end

  def test_a_scene_class_s_own_number_shown_in_initialize_follows_it
    answer = proc do
      screen :tiled
      tick = 0
      # Drawn above game_loop, as setup: a scene class draws in `initialize`, and setup words follow
      # the game. A line of a `scene` block shows what was so on that line, so it is not the answer.
      draw_number tick, 8, 8, :white
      scene(:title) { tick += 1 }
      mode = :title
      game_loop { call mode }
    end
    shows_as_a_scene_block_does(NUMBER_AREA, answer, proc do
      screen :tiled
      title = scene AnswerOwnFieldScene
      game_loop { title.update }
    end)
  end

  def test_a_mark_a_scene_class_makes_in_initialize_follows_its_offset
    answer = proc do
      screen :tiled
      image(:hero, "#" => :red) { SOLID_TILE }
      image(:tag, "#" => :white) { SOLID_TILE }
      hero = sprite :hero, at: [40, 40]
      across = 0
      scene(:title) { mark over: hero, with: :tag, offset: [across, 0] }
      mode = :title
      game_loop do
        across += 2
        call mode
      end
    end
    shows_as_a_scene_block_does([36, 32, 40, 8], answer, proc do
      screen :tiled
      image(:hero, "#" => :red) { SOLID_TILE }
      image(:tag, "#" => :white) { SOLID_TILE }
      hero = sprite :hero, at: [40, 40]
      clock = AnswerClock.new(0)
      title = scene AnswerMarkScene, clock, hero
      game_loop do
        clock.tick += 2
        title.update
      end
    end)
  end

  def test_a_number_shown_in_a_block_or_a_superclass_s_initialize_follows_it
    shows_the_clock(AnswerBlockScene)
    shows_the_clock(AnswerInheritedScene)
  end

  def test_a_line_a_scene_class_shows_under_a_test_the_game_changes_is_refused
    refused("draw_number if clock.tick > 3", /`draw_number` under a test of a number that the game changes, in `initialize`/) do
      screen :tiled
      clock = AnswerClock.new(0)
      title = scene AnswerTestedScene, clock
      game_loop do
        clock.tick += 1
        title.update
      end
    end
  end

  def test_a_line_below_a_return_on_a_test_the_game_changes_is_refused
    [AnswerLeftEarlyScene, AnswerNeverReachedScene, AnswerLeftBlockScene].each do |scene_class|
      refused(scene_class.name, /`draw_number` under a test of a number that the game changes, in `initialize`/) do
        screen :tiled
        clock = AnswerClock.new(0)
        title = scene scene_class, clock
        game_loop do
          clock.tick += 1
          title.update
        end
      end
    end
  end

  def test_a_flipbooks_beat_a_scene_class_is_given_is_refused_as_in_the_game_block
    refused("rate: clock.tick", /needs a positive rate/) do
      screen :tiled
      clock = AnswerClock.new(4)
      title = scene AnswerRateScene, clock
      game_loop do
        clock.tick += 1
        title.update
      end
    end
  end

  def test_numbers_a_scene_class_shows_that_never_change_stay_as_they_are
    game = proc do
      screen :tiled
      clock = AnswerClock.new(7)
      title = scene AnswerFixedScene, clock
      game_loop { title.update }
    end
    shows_alike([8, 8, 56, 8], game, game, changes: false)
  end

  def test_a_number_a_method_of_a_scene_class_shows_is_refused
    refused("show(clock) in initialize", /method that setup calls.*write `draw_number` as a line of `initialize`/m) do
      screen :tiled
      clock = AnswerClock.new(0)
      title = scene AnswerHelperScene, clock
      game_loop do
        clock.tick += 1
        title.update
      end
    end
  end

  # --- keywords handed on by `**` ---

  def test_keywords_of_a_hash_setup_made_are_shown
    game = proc do
      screen :tiled
      shown = 0
      look = { showing: 1 }
      draw_text "AB", 8, 8, %i[white red], **look
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_keywords_of_a_hash_made_outside_the_game_are_shown
    look = { showing: 1 }
    game = proc do
      screen :tiled
      shown = 0
      draw_text "AB", 8, 8, %i[white red], **look
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  # The answer is the same line with the item written out as the keyword, which follows it.
  def test_an_item_the_game_changes_in_a_hash_handed_on_is_followed
    answer = proc do
      screen :tiled
      look = { showing: false }
      draw_text "AB", 8, 8, %i[white red], showing: look[:showing]
      game_loop { look[:showing] = !look[:showing] }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      look = { showing: false }
      draw_text "AB", 8, 8, %i[white red], **look
      game_loop { look[:showing] = !look[:showing] }
    end)
  end

  def test_the_keyword_written_later_wins_over_one_handed_on
    answer = proc do
      screen :tiled
      lit = 0
      draw_text "AB", 8, 8, %i[white red], showing: lit == 1
      game_loop { lit = 1 - lit }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      lit = 0
      held = { showing: 1 }
      draw_text "AB", 8, 8, %i[white red], **held, showing: lit == 1
      game_loop { lit = 1 - lit }
    end)
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      lit = 0
      other = {}
      draw_text "AB", 8, 8, %i[white red], showing: lit == 1, **other
      game_loop { lit = 1 - lit }
    end)
    # A local of a block inside setup keeps what Ruby gave, over an item the game changes.
    shown = proc do
      screen :tiled
      lit = 0
      draw_text "AB", 8, 8, %i[white red], showing: 1
      game_loop { lit = 1 - lit }
    end
    kept = proc do
      screen :tiled
      held = { showing: 0 }
      [1].each { |one| draw_text "AB", 8, 8, %i[white red], **held, showing: one }
      game_loop { held[:showing] = 0 }
    end
    shows_alike(NUMBER_AREA, shown, kept, changes: false)
  end

  def test_keywords_a_double_splat_cannot_hand_on_are_refused
    refused("a Hash that loses the key", /`\*\*` of a Hash that gains or loses a key/) do
      screen :tiled
      look = { showing: 1 }
      draw_text "AB", 8, 8, %i[white red], **look
      game_loop { look.delete(:showing) }
    end
    refused("a Hash setup changes later", /`draw_text` given a number that setup changes on a later line/) do
      screen :tiled
      look = { showing: 1 }
      draw_text "AB", 8, 8, %i[white red], **look
      look[:showing] = 0
      game_loop { nil }
    end
    refused("a loop's stop_when", /`repeat` given its keywords by `\*\*`/) do
      screen :tiled
      lit = 0
      stop = { stop_when: false }
      repeat(3, **stop) { lit += 1 }
      game_loop { nil }
    end
  end

  # A sprite reads none of `at:` again, so a `**` of a block local that holds only that is what
  # Ruby handed it.
  def test_a_double_splat_holding_nothing_the_verb_reads_again_is_left_to_ruby
    answer = proc do
      screen :tiled
      image(:dot, "#" => :red) { SOLID_TILE }
      sprite :left, image: :dot, at: [8, 8]
      sprite :right, image: :dot, at: [30, 8]
      game_loop { nil }
    end
    game = proc do
      screen :tiled
      image(:dot, "#" => :red) { SOLID_TILE }
      { left: { at: [8, 8] }, right: { at: [30, 8] } }.each { |name, spot| sprite name, image: :dot, **spot }
      game_loop { nil }
    end
    shows_alike([0, 0, 48, 16], answer, game, changes: false)
  end

  # --- what reads once, or never changes ---

  def test_a_sprites_start_reads_the_number_once
    game = proc do
      screen :tiled
      image(:dot, "#" => :red) { SOLID_TILE }
      across = 8
      sprite :dot, at: [across, 8]
      game_loop { across += 4 }
    end
    shows_alike([0, 0, 48, 16], game, game, changes: false)
  end

  def test_a_number_the_game_never_changes_stays_as_it_is
    game = proc do
      screen :tiled
      score = 42
      shown = 0
      draw_number score, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_a_number_a_hash_holds_that_the_game_never_changes_stays_as_it_is
    game = proc do
      screen :tiled
      stats = { score: 42 }
      shown = 0
      draw_number stats[:score], 8, 8, :white
      game_loop { shown += stats[:score] }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  # A block in the line has locals of its own, which no line of setup can change.
  def test_a_number_worked_out_with_a_block_of_its_own_stays_as_it_is
    game = proc do
      screen :tiled
      shown = 0
      draw_number [3, 4].each { |each| each * 2 }.first, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_a_number_drawn_on_a_painted_screen_is_drawn_once
    game = proc do
      score = 3
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_words_under_a_test_of_a_number_the_game_never_changes_are_shown
    game = proc do
      screen :tiled
      level = 1
      shown = 0
      draw_text "B", 8, 8, :white if level == 1
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  # --- what is refused ---

  def test_words_under_a_test_of_a_number_the_game_changes_are_refused
    refused("draw_text ... if blink == 1", /`draw_text` under a test of a number that the game changes/, on: :compiled) do
      screen :tiled
      blink = 1
      draw_text "B", 140, 20, :white if blink == 1
      game_loop { blink = 1 - blink }
    end
  end

  def test_a_number_setup_changes_after_it_is_shown_is_refused
    refused("score = 5 after draw_number score", /`draw_number` given a number that setup changes on a later line/, on: :compiled) do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      score = 5
      game_loop { score += 1 }
    end
  end

  def test_a_flipbooks_beat_the_game_changes_is_refused_as_today
    beat = proc do
      screen :tiled
      image(:one, "#" => :red) { SOLID_TILE }
      image(:two, "#" => :white) { SOLID_TILE }
      speed = 6
      sprite :coin, at: [8, 8], frames: %i[one two], rate: speed
      game_loop { speed += 1 }
    end
    %i[compiled].each { |front_end| refused("rate: speed", /needs a positive rate/, on: front_end, &beat) }
  end

  def test_a_number_worked_out_from_a_part_is_refused_as_today
    skip_when_shortcut_is_off(:copies_left_out, "it holds the words of a refusal that rests on no copy")
    working_out = proc do
      screen :tiled
      hud = AnswerReadingHud.new
      draw_number hud.shown, 8, 8, :white
      game_loop { hud.lose }
    end
    refused("draw_number hud.shown", /draw_number follows a variable/, on: :compiled, &working_out)
  end

  def test_words_setup_works_out_show_as_ruby_holds_them
    answer = proc do
      screen :tiled
      draw_text "LOW", 8, 8, :white
      draw_text "S 0", 8, 16, :white
      game_loop {}
    end
    game = proc do
      screen :tiled
      score = 0
      level = score > 5 ? "HIGH" : "LOW"
      label = "S #{score}"
      draw_text level, 8, 8, :white
      draw_text label, 8, 16, :white
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 40, 16], answer, game, changes: false)
  end

  def test_words_a_local_holds_written_out_are_shown
    game = proc do
      screen :tiled
      shown = 0
      label = "SCORE"
      draw_text label, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
    picked = proc do
      screen :tiled
      shown = 0
      big = false
      title = big ? "SUPER BOUNCE" : "BOUNCE"
      draw_text title, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike([8, 8, 80, 8], picked, picked, changes: false)
  end

  # A game for several consoles keeps what each one is given in a table, and reads words from it.
  def test_words_read_from_a_constant_table_are_shown
    written = proc do
      screen :tiled
      shown = 0
      draw_text "SUPER", 8, 8, :white
      game_loop { shown += 1 }
    end
    from_constant = proc do
      screen :tiled
      shown = 0
      draw_text AnswerCut::PLAIN.title, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike([8, 8, 80, 8], from_constant, written, changes: false)
    from_row = proc do
      screen :tiled
      shown = 0
      here = AnswerCut::ROWS.find { |_, cut| cut.balls == 1 }.last
      draw_text here.title, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike([8, 8, 80, 8], from_row, written, changes: false)
  end

  def test_words_worked_out_and_put_in_a_row_show_as_ruby_holds_them
    answer = proc do
      screen :tiled
      draw_text "S 0", 8, 8, :white
      game_loop {}
    end
    game = proc do
      screen :tiled
      score = 0
      label = AnswerCut.new("S #{score}", 1)
      draw_text label.title, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 40, 8], answer, game, changes: false)
  end

  # Each shape setup can change a number in after the line took it.
  def test_a_number_setup_changes_after_it_is_shown_in_any_shape_is_refused
    words = /`draw_number` given a number that setup changes on a later line/
    refused("held[0] = 5", words, on: :compiled) do
      screen :tiled
      held = [0]
      draw_number held[0], 8, 8, :white
      held[0] = 5
      game_loop { held[0] += 1 }
    end
    refused("rows[0][0] = 5", words, on: :compiled) do
      screen :tiled
      rows = [[0]]
      draw_number rows[0][0], 8, 8, :white
      rows[0][0] = 5
      game_loop { rows[0][0] += 1 }
    end
    refused("held.score = 5", words, on: :compiled) do
      screen :tiled
      held = Struct.new(:score).new(0)
      draw_number held.score, 8, 8, :white
      held.score = 5
      game_loop { held.score += 1 }
    end
    refused("@score = 5", words, on: :compiled) do
      screen :tiled
      @score = 0
      draw_number @score, 8, 8, :white
      @score = 5
      game_loop { @score += 1 }
    end
  end

  def test_numbers_a_block_hands_that_change_are_refused
    words = /given a local of a block inside setup, where the number can change/
    # A call the line makes with the block's local may read anything; and what the walk cannot build may be anything.
    refused("list.fetch(at)", words, on: :compiled) do
      screen :tiled
      list = [5]
      shown = 0
      [0].each { |at| draw_number list.fetch(at), 8, 8, :white }
      game_loop { shown += 1 }
    end
    refused("\"ab\".each_char", words, on: :compiled) do
      screen :tiled
      shown = 0
      "ab".each_char.with_index { |_letter, at| draw_number at, 8 + (at * 24), 8, :white }
      game_loop { shown += 1 }
    end
    refused("[a, b].each", words, on: :compiled) do
      screen :tiled
      left = right = 0
      [left, right].each_with_index { |number, at| draw_number number, 8 + (at * 24), 8, :white }
      game_loop do
        left += 1
        right += 2
      end
    end
  end

  def test_a_number_given_in_a_method_setup_calls_is_refused
    refused("a part's method that shows its number", /`draw_number` given a number in a method that setup calls/, on: :compiled) do
      screen :tiled
      hud = AnswerReadingHud.new
      hud.show(self)
      game_loop { hud.gain }
    end
  end

  # A part handed over is the same part wherever it goes, so what the method reads of it is the part's own place.
  def test_a_number_a_method_setup_calls_reads_of_a_part_it_is_handed_that_never_changes_is_shown
    game = proc do
      screen :tiled
      shown = 0
      hud = AnswerReadingHud.new
      AnswerReadingHud.new.show_score_of(self, hud)
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_a_number_a_method_setup_calls_reads_of_a_part_it_is_handed_that_the_game_changes_is_refused
    refused("hud.show_score_of(self, hud)", /`draw_number` given a number in a method that setup calls/, on: :compiled) do
      screen :tiled
      hud = AnswerReadingHud.new
      AnswerReadingHud.new.show_score_of(self, hud)
      game_loop { hud.gain }
    end
  end

  def test_a_number_a_method_setup_calls_is_handed_is_refused
    refused("hud.show_given(self, score)", /`draw_number` given a number in a method that setup calls/, on: :compiled) do
      screen :tiled
      score = 0
      AnswerReadingHud.new.show_given(self, score)
      game_loop { score += 1 }
    end
  end

  def test_two_calls_on_one_line_of_a_method_setup_calls_are_refused
    refused("hud.show_twice(self)", /Two calls of `draw_number` on one line/, on: :compiled) do
      screen :tiled
      shown = 0
      AnswerReadingHud.new.show_twice(self)
      game_loop { shown += 1 }
    end
  end

  def test_words_written_out_in_a_method_setup_calls_are_shown
    game = proc do
      screen :tiled
      AnswerReadingHud.new.label(self)
      shown = 0
      game_loop { shown += 1 }
    end
    shows_alike([8, 20, 16, 8], game, game, changes: false)
  end

  # `Array.new` hands its block the count's own numbers, so the constant it is called on is no input
  # of the game's.
  def test_an_array_new_block_in_setup_shows_its_own_numbers
    answer = proc do
      screen :tiled
      score = 0
      draw_number 0, 8, 8, :white
      draw_number 1, 32, 8, :white
      draw_number 2, 56, 8, :white
      game_loop { score += 1 }
    end
    written = proc do
      screen :tiled
      score = 0
      Array.new(3) { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { score += 1 }
    end
    held = proc do
      screen :tiled
      score = 0
      count = 3
      ::Array.new(count) { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { score += 1 }
    end
    [written, held, array_new_in_a_method(3)].each { |game| shows_alike([8, 8, 56, 8], answer, game, changes: false) }
  end

  # The sprites stand where each line puts them, and each steps its frames at its own rate.
  def test_sprites_made_by_array_new_take_their_own_rate
    answer = proc do
      screen :tiled
      image(:red_art, "#" => :red) { SOLID_TILE }
      image(:blue_art, "#" => :blue) { SOLID_TILE }
      sprite :walker_0, at: [8, 16], frames: %i[red_art blue_art], rate: 2
      sprite :walker_1, at: [32, 16], frames: %i[red_art blue_art], rate: 3
      ticks = 0
      game_loop { ticks += 1 }
    end
    shows_alike([8, 16, 32, 8], answer, sprites_by_array_new(2, 2))
  end

  # An Enumerator a block's method is called on is walked through to what it goes over.
  def test_a_block_of_an_enumerator_in_setup_shows_its_own_numbers
    answer = proc do
      screen :tiled
      score = 0
      draw_number 0, 8, 8, :white
      draw_number 1, 32, 8, :white
      game_loop { score += 1 }
    end
    mapped = proc do
      screen :tiled
      score = 0
      [7, 9].map.with_index { |_item, at| draw_number at, 8 + (at * 24), 8, :white }
      game_loop { score += 1 }
    end
    counted = proc do
      screen :tiled
      score = 0
      [7, 9].each.with_index(0) { |_item, at| draw_number at, 8 + (at * 24), 8, :white }
      game_loop { score += 1 }
    end
    [mapped, counted].each { |game| shows_alike([8, 8, 32, 8], answer, game, changes: false) }
  end

  def test_a_local_a_block_in_setup_sets_from_fixed_values_is_shown
    answer = proc do
      screen :tiled
      score = 0
      draw_number 10, 8, 8, :white
      draw_number 21, 40, 8, :white
      draw_text "P0", 8, 24, :white
      draw_text "P1", 40, 24, :white
      game_loop { score += 1 }
    end
    game = proc do
      screen :tiled
      score = 0
      base = 10
      Array.new(2) do |i|
        number = base + (i * 11)
        draw_number number, 8 + (i * 32), 8, :white
        label = "P#{i}"
        draw_text label, 8 + (i * 32), 24, :white
      end
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 56, 24], answer, game, changes: false)
  end

  # An `Array.new` reached through a local or a call is not seen to be Ruby's own.
  def test_array_new_on_a_path_that_holds_more_than_constants_is_refused
    words = /given a local of a block inside setup, where the number can change/
    refused("a path from a local", words, on: :compiled) do
      screen :tiled
      score = 1
      own = AliasedArrayPath
      own::Alias.new(2) { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { score += 1 }
    end
    refused("a path from a call", words, on: :compiled) do
      screen :tiled
      score = 1
      holder = AliasedArrayPath.new
      holder.class::Alias.new(2) { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { score += 1 }
    end
  end

  # A block of setup inside another one: the inner call goes over a number the game changes.
  def test_a_number_the_game_changes_beside_the_outer_blocks_local_is_refused
    words = /given a local of a block inside setup, where the number can change/
    refused("Array.new(i + score)", words, on: :compiled) do
      screen :tiled
      score = 1
      1.times { |i| Array.new(i + score) { |k| draw_number k, 8 + (k * 24), 8, :white } }
      game_loop { score += 1 }
    end
    refused("[i, score].each.with_index", words, on: :compiled) do
      screen :tiled
      score = 1
      1.times { |i| [i, score].each.with_index { |v, k| draw_number v, 8 + (k * 24), 8, :white } }
      game_loop { score += 1 }
    end
    refused("i.step(i + score).with_index", words, on: :compiled) do
      screen :tiled
      score = 1
      1.times { |i| i.step(i + score).with_index { |v, k| draw_number v, 8 + (k * 24), 8, :white } }
      game_loop { score += 1 }
    end
  end

  def test_a_count_a_block_in_setup_works_out_from_the_games_numbers_is_refused
    words = /given a local of a block inside setup, where the number can change/
    refused("a local set from the game's number", words, on: :compiled) do
      screen :tiled
      score = 1
      1.times do
        count = score
        Array.new(count) { |k| draw_number k, 8 + (k * 24), 8, :white }
      end
      game_loop { score += 1 }
    end
    refused("a local set under a test of it", words, on: :compiled) do
      screen :tiled
      score = 1
      1.times do
        count = 1
        count = 2 if score > 3
        Array.new(count) { |k| draw_number k, 8 + (k * 24), 8, :white }
      end
      game_loop { score += 1 }
    end
    refused("an item of a list the game changes", words, on: :compiled) do
      screen :tiled
      list = [1, 2]
      1.times { |i| Array.new(i + list[0]) { |k| draw_number k, 8 + (k * 24), 8, :white } }
      game_loop { list[0] += 1 }
    end
  end

  # A block around an Array.new that names its argument `it` is read as one that names it.
  def test_an_array_new_in_a_block_that_names_its_argument_it_shows_its_counts
    answer = proc do
      screen :tiled
      score = 1
      draw_number 0, 8, 8, :white
      draw_number 1, 32, 8, :white
      draw_number 2, 56, 8, :white
      game_loop { score += 1 }
    end
    game = proc do
      screen :tiled
      score = 1
      2.times { Array.new(3) { |k| draw_number k, 8 + (k * 24), 8, :white } if it > 0 }
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 72, 8], answer, game, changes: false)
  end

  def test_a_count_a_block_in_setup_works_out_from_fixed_values_is_shown
    answer = proc do
      screen :tiled
      score = 0
      draw_number 0, 8, 8, :white
      draw_number 1, 32, 8, :white
      game_loop { score += 1 }
    end
    game = proc do
      screen :tiled
      score = 0
      base = 1
      1.times do |i|
        count = base + i
        count += 1
        Array.new(count) { |k| draw_number k, 8 + (k * 24), 8, :white }
      end
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 32, 8], answer, game, changes: false)
  end

  def test_a_block_handed_the_games_numbers_is_refused_in_each_shape
    words = /given a local of a block inside setup, where the number can change/
    refused("Array.new(count) the game changes", words, on: :compiled) do
      screen :tiled
      count = 2
      Array.new(count) { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { count += 1 }
    end
    refused("i + score", words, on: :compiled) do
      screen :tiled
      score = 0
      Array.new(2) { |i| draw_number i + score, 8 + (i * 24), 8, :white }
      game_loop { score += 1 }
    end
    refused("times on a number the game changes", words, on: :compiled) do
      screen :tiled
      count = 2
      count.times { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { count += 1 }
    end
    refused("step by a number the game changes", words, on: :compiled) do
      screen :tiled
      stride = 1
      0.step(4, stride).with_index { |number, i| draw_number number, 8 + (i * 24), 8, :white }
      game_loop { stride += 1 }
    end
    refused("each_slice of a number the game changes", words, on: :compiled) do
      screen :tiled
      size = 2
      [1, 2, 3, 4].each_slice(size).with_index { |_slice, i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { size += 1 }
    end
    refused("list.each.with_index", words, on: :compiled) do
      screen :tiled
      list = [4, 5]
      list.each.with_index { |number, i| draw_number number, 8 + (i * 24), 8, :white }
      game_loop { list[0] += 1 }
    end
  end

  # +count+ lines of numbers, the count handed by the method around the game.
  private def array_new_in_a_method(count)
    proc do
      screen :tiled
      score = 0
      Array.new(count) { |i| draw_number i, 8 + (i * 24), 8, :white }
      game_loop { score += 1 }
    end
  end

  # +walkers+ sprites, each stepping its frames a frame slower than the last, the first every +rate+ frames.
  private def sprites_by_array_new(walkers, rate)
    proc do
      screen :tiled
      image(:red_art, "#" => :red) { SOLID_TILE }
      image(:blue_art, "#" => :blue) { SOLID_TILE }
      frames = %i[red_art blue_art]
      Array.new(walkers) { |i| sprite :"walker_#{i}", at: [8 + (i * 24), 16], frames: frames, rate: rate + i }
      ticks = 0
      game_loop { ticks += 1 }
    end
  end

  def test_a_local_of_a_block_in_setup_is_refused
    refused("a lambda that shows its argument", /`draw_number` given a local of a block inside setup/, on: :compiled) do
      screen :tiled
      score = 0
      show = ->(number) { draw_number number, 8, 8, :white }
      show.call(score)
      game_loop { score += 1 }
    end
  end

  # Each way a test can pick whether a HUD line runs.
  def test_words_under_each_kind_of_test_are_refused
    words = /`draw_text` under a test of a number that the game changes/
    refused("blink == 1 && draw_text", words, on: :compiled) do
      screen :tiled
      blink = 1
      blink == 1 && draw_text("B", 140, 20, :white)
      game_loop { blink = 1 - blink }
    end
    refused("case blink when 1", words, on: :compiled) do
      screen :tiled
      blink = 1
      case blink
      when 1 then draw_text "B", 140, 20, :white
      end
      game_loop { blink = 1 - blink }
    end
    refused("case when blink == 1", words, on: :compiled) do
      screen :tiled
      blink = 1
      case
      when blink == 1 then draw_text "B", 140, 20, :white
      end
      game_loop { blink = 1 - blink }
    end
    refused("a test of a block's own local", words, on: :compiled) do
      screen :tiled
      blink = 1
      [1].each { |one| draw_text "B", 140, 20, :white if one == blink }
      game_loop { blink = 1 - blink }
    end
  end

  # Two calls on one line are told apart by the column each starts at, so each goes on showing
  # its own number.
  def test_two_calls_on_one_line_each_show_their_own_number
    answer = proc do
      screen :tiled
      score = 0
      lives = 9
      draw_number score, 8, 8, :white
      draw_number lives, 40, 8, :white
      game_loop { score += 1 }
    end
    game = proc do
      screen :tiled
      score = 0
      lives = 9
      draw_number score, 8, 8, :white; draw_number lives, 40, 8, :white # rubocop:disable Style/Semicolon -- the case
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 48, 8], answer, game)
  end

  def test_arguments_handed_on_whole_are_refused
    refused("draw_number(*given)", /`draw_number` given its arguments by `\*`/, on: :compiled) do
      screen :tiled
      score = 0
      given = [score, 8, 8, :white]
      draw_number(*given)
      game_loop { score += 1 }
    end
    # A block inside setup hands its Hash to Ruby alone, so the compiler cannot read what is in it.
    refused("layer(:glass, **given) in a block", /`layer` given its keywords by `\*\*`/, on: :compiled) do
      screen :tiled
      layers :glass
      [{ transparency: 50 }].each { |given| layer(:glass, **given) { nil } }
      game_loop { nil }
    end
  end

  # A method with an effect is the game's to run each frame, and setup's one time: Ruby ran it once, as the line was
  # read, and nothing runs it again as setup ends.
  def test_a_number_from_a_method_with_an_effect_is_refused
    refused("hud.counted", /given a number that the game works out in steps/, on: :compiled) do
      screen :tiled
      hud = AnswerReadingHud.new
      shown = 0
      draw_number hud.counted, 8, 8, :white
      game_loop { shown += 1 }
    end
  end

  def test_a_number_worked_out_by_code_that_changes_the_game_is_refused
    refused("draw_number hud.gain", /given a number that the game works out in steps/, on: :compiled) do
      screen :tiled
      hud = AnswerReadingHud.new
      draw_number hud.gain, 8, 8, :white
      game_loop { hud.gain }
    end
  end

  # The verb called by game code, not by setup: its own error, as today.
  def test_a_number_drawn_in_game_loop_is_refused_as_today
    %i[compiled].each do |front_end|
      refused("draw_number in game_loop", /Call draw_number once, above your game_loop/, on: front_end) do
        screen :tiled
        score = 0
        game_loop do
          score += 1
          draw_number score, 8, 8, :white
        end
      end
    end
  end

  # A once's block runs as setup code of the once's while building (Once#run_as_setup), and its rules hold.
  def test_a_number_a_once_draws_is_left_to_the_once
    refused("once { draw_number 5 }", /Call draw_number once, above your game_loop/, on: :compiled) do
      screen :tiled
      game_loop { once { draw_number 5, 8, 8, :white } }
    end
  end

  def test_a_verb_given_no_arguments_says_so_as_today
    %i[compiled].each do |front_end|
      refused("mark with nothing", /missing keywords?: :over/, on: front_end) do
        screen :tiled
        mark
        game_loop { nil }
      end
    end
  end
end
