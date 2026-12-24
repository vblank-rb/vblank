# frozen_string_literal: true

require "test_helper"
require "stringio"

LoneFish = Struct.new(:x, :y) { drawn_as :fish }
KeptPlace = Struct.new(:x, :y)
class LoneEel < LoneFish; end
# A table of starting places, made above any game.
FISH_STARTS = Ractor.make_shareable([LoneFish.new(8, 8), LoneFish.new(40, 8)])

# A Struct with `drawn_as` is on the screen only while an Array holds it. A game that makes things
# of one and has no Array that draws any shows nothing of it, so the build says which Struct,
# where, and the Array to write. A thing left over from a Struct that is drawn says nothing.
class TestIRGuardrailDrawnThingInNoArray < Minitest::Test
  private def build_warnings(&body)
    err = StringIO.new
    VBlank.build("LONE", console: :gba, out: StringIO.new, err: err) do
      screen :tiled
      image(:fish, "#" => :red) { "########\n" * 8 }
      sprite :fish, at: [200, 140]
      instance_exec(&body)
    end
    err.string
  end

  private def assert_quiet(said) = refute_match(/nothing of/, said)

  def test_a_struct_nothing_draws_is_said_with_its_line_and_the_array_to_write
    line = __LINE__ + 2
    said = build_warnings do
      hero = LoneFish.new(8, 8)
      game_loop { hero.x += 1 }
    end

    assert_match(/test_ir_guardrail_drawn_thing_in_no_array\.rb:#{line}: nothing of LoneFish is drawn/, said)
    assert_match(/while an Array that the game loop uses holds it/, said)
    assert_match(/`things = Array\.new\(capacity: 16\)`.*`things << LoneFish\.new\(\.\.\.\)` in place of this line/, said)
    assert_match(/In a scene class, the Array is `@things`/, said)
  end

  def test_one_warning_for_a_struct_however_many_things
    said = build_warnings do
      one = LoneFish.new(8, 8)
      two = LoneFish.new(24, 8)
      game_loop { one.x += two.x }
    end

    assert_equal 1, said.scan("nothing of LoneFish").size
  end

  def test_things_handed_straight_to_a_verb_that_keeps_no_array_are_said
    said = build_warnings do
      post = sprite :fish, at: [40, 40]
      draw_in_order(post, [LoneFish.new(8, 8)])
      game_loop {}
    end

    assert_match(/nothing of LoneFish is drawn/, said)
  end

  def test_a_thing_in_a_row_that_starts_with_something_else_is_said
    said = build_warnings do
      pair = [KeptPlace.new(1, 1), LoneFish.new(8, 8)]
      game_loop {}
    end

    assert_match(/nothing of LoneFish is drawn/, said)
  end

  # The words for the Array +written+, whose first item +first+ is no LoneFish: none of it is drawn.
  private def first_item_words(written, first)
    Regexp.new(Regexp.escape("the LoneFish things in the Array `#{written}` are not drawn. The first item " \
                             "of `#{written}` is #{first}, and an Array is drawn only where its first item " \
                             "is a LoneFish."))
  end

  def test_an_array_that_begins_with_something_else_says_its_first_item_must_be_a_thing
    { "nil" => nil, "the number 0" => 0, "a KeptPlace" => KeptPlace.new(1, 1) }.each do |words, first|
      said = build_warnings do
        school = Array.new(capacity: 4)
        school << first << LoneFish.new(8, 8)
        game_loop do
          school.each { |_each| school[1].x += 1 }
        end
      end

      assert_match(first_item_words("school", words), said)
      refute_match(/nothing of/, said)
    end
  end

  # A wave as its pass and the place its fish starts at, read by index or walked with gaps, beside
  # the Array that draws the fish made from it.
  def test_a_place_to_copy_from_beside_an_array_that_draws_the_struct_says_nothing
    said = build_warnings do
      wave = [3, LoneFish.new(40, 60)]
      slots = [nil, LoneFish.new(8, 8)]
      school = Array.new(capacity: 4)
      passes = 0
      game_loop do
        passes += 1
        school << LoneFish.new(wave[1].x, wave[1].y) if passes == wave[0]
        slots.each_with_index { |fish, i| school << LoneFish.new(fish.x, fish.y) if fish && i == passes }
      end
    end

    assert_quiet(said)
  end

  def test_a_row_of_a_table_of_things_says_nothing_of_its_first_item
    said = build_warnings do
      waves = [[1, LoneFish.new(40, 60)], [3, LoneFish.new(80, 90)]]
      school = Array.new(capacity: 4)
      passes = 0
      game_loop do
        passes += 1
        school << LoneFish.new(waves[0][1].x, 8) if passes == waves[0][0]
      end
    end

    assert_quiet(said)
  end

  def test_a_thing_the_game_loop_makes_and_keeps_in_a_variable_is_said
    line = __LINE__ + 3
    said = build_warnings do
      hero = nil
      game_loop { hero = LoneFish.new(8, 8) if pressed(:a) }
    end

    assert_match(/test_ir_guardrail_drawn_thing_in_no_array\.rb:#{line}: nothing of LoneFish is drawn/, said)
  end

  def test_a_thing_the_game_loop_makes_and_keeps_in_a_local_is_said
    said = build_warnings do
      game_loop do
        fish = LoneFish.new(8, 8)
        fish.x += 1
      end
    end

    assert_match(/nothing of LoneFish is drawn/, said)
  end

  def test_a_thing_the_game_loop_makes_and_an_object_keeps_is_said
    said = build_warnings do
      keeper = Class.new do
        def initialize = @fish = nil

        def catch_one(now)
          @fish = LoneFish.new(8, 8) if now
        end
      end.new
      game_loop { keeper.catch_one(pressed(:a)) }
    end

    assert_match(/nothing of LoneFish is drawn/, said)
  end

  def test_a_thing_the_game_loop_adds_to_an_array_says_nothing
    said = build_warnings do
      school = Array.new(capacity: 4)
      game_loop { school << LoneEel.new(8, 8) if pressed(:a) }
    end

    assert_quiet(said)
  end

  def test_a_constant_array_the_game_loop_only_reads_is_said
    line = __LINE__ + 3
    said = build_warnings do
      total = 0
      game_loop { FISH_STARTS.each { |fish| total += fish.x } }
    end

    assert_match(/test_ir_guardrail_drawn_thing_in_no_array\.rb:#{line}: nothing of LoneFish is drawn/, said)
    assert_match(/constant Array `FISH_STARTS`.*`things = FISH_STARTS\.map\(&:dup\)`/, said)
  end

  def test_a_constant_array_copied_in_setup_says_nothing
    said = build_warnings do
      things = FISH_STARTS.map(&:dup)
      game_loop { things.each { |fish| fish.x += 1 } }
    end

    assert_quiet(said)
  end

  # What draws a thing may be left out of a smaller build.
  def test_a_slice_says_nothing
    game = VBlank.game("SLICED", consoles: %i[gba], features: { school: [], rocks: [] },
                                 slices: { alone: { features: %i[rocks] } }) do
      screen :tiled
      image(:fish, "#" => :red) { "########\n" * 8 }
      sprite :fish, at: [200, 140]
      shown = setting(:room, 1) == 1 && feature?(:school)
      hero = LoneFish.new(8, 8)
      school = shown ? [hero] : []
      game_loop { school.each { |fish| fish.x += 1 } }
    end
    [game.slice(:alone), game.with_settings(room: 2)].each do |handle|
      said = StringIO.new
      handle.build_rom(out: StringIO.new, err: said, profile: false)

      assert_quiet(said.string)
    end
  end

  def test_things_in_an_array_say_nothing
    said = build_warnings do
      school = [LoneFish.new(8, 8), LoneFish.new(24, 8)]
      game_loop { school.each { |fish| fish.x += 1 } }
    end

    assert_quiet(said)
  end

  def test_a_starting_place_copied_by_hand_says_nothing
    said = build_warnings do
      start = LoneFish.new(8, 8)
      school = Array.new(capacity: 4)
      game_loop { school << LoneFish.new(start.x, start.y) if pressed(:a) }
    end

    assert_quiet(said)
  end

  def test_a_thing_popped_or_left_out_says_nothing
    said = build_warnings do
      school = [LoneFish.new(8, 8), LoneFish.new(24, 8)]
      boss = school.pop
      near = [LoneFish.new(8, 40), LoneFish.new(200, 40)].select { |fish| fish.x < 20 }
      game_loop do
        school.each { |fish| fish.x += boss.x }
        near.each { |fish| fish.x += 1 }
      end
    end

    assert_quiet(said)
  end

  def test_a_table_a_helper_makes_and_the_game_copies_says_nothing
    said = build_warnings do
      def self.shapes = [LoneFish.new(8, 8)]
      school = shapes.map(&:dup)
      game_loop { school.each { |fish| fish.x += 1 } }
    end

    assert_quiet(said)
  end

  def test_things_an_object_of_the_game_holds_in_an_array_say_nothing
    said = build_warnings do
      @school = [LoneFish.new(8, 8)]
      game_loop { @school.each { |fish| fish.x += 1 } }
    end

    assert_quiet(said)
  end
end
