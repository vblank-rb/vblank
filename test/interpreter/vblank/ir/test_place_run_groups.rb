# frozen_string_literal: true

require "test_helper"
require "place_order_program"

# Which shapes of a run are drawn together (IR::PlaceRun#order_statements): shapes that touch are
# one group, whichever is written first. Asked of the statements themselves, since a picture can
# come out right with a group split.
class TestPlaceRunGroups < Minitest::Test
  MOST = 24

  # Halving the distances to fit the run's numbers rounds them, so two shapes are only held to be
  # one group where they overlap by more than the rounding: this part of the farthest distance.
  SLACK = 1.0 / 1000

  private def ordered(set)
    run = VBlank::IR::Backends::Reference.new.run(PlaceOrderProgram.program([set], most: MOST), frames: 1)

    assert_equal 1, run[:done], "#{set.name} was not ordered in one frame"
    PlaceOrderProgram.answers(run, [set]).first
  end

  private def written(name) = PlaceOrderProgram.written(MOST).find { _1.name == name }

  def test_shapes_that_touch_are_one_group_whichever_is_written_first
    { "two that touch, the second to the left" => [[0, 1]],
      "a lone shape, then two that touch" => [[0], [1, 2]],
      "three in a line, the middle one last" => [[0, 1, 2]],
      "just touching" => [[0, 1]],
      "touching at one point" => [[0, 1]],
      "two joined by one touching both" => [[0, 1, 2]],
      "just apart" => [[0], [1]],
      "a full room, written from the right" => [(0...MOST).to_a],
      "a full room, all apart" => Array.new(MOST) { [_1] } }.each do |name, groups|
      assert_equal groups, ordered(written(name)).groups, name
    end
  end

  def test_every_pair_of_shapes_that_overlap_is_in_one_group_and_each_group_is_drawn_together
    PlaceOrderProgram.drawn(120, MOST).each do |set|
      answer = ordered(set)

      assert_equal (0...set.balls.length).to_a, answer.order.sort, "#{set.name}: every shape drawn once"
      assert_equal answer.owners.uniq.length, answer.order.map { answer.owners[_1] }.chunk_while { _1 == _2 }.count,
                   "#{set.name}: each group drawn together"
      overlapping(set).each do |a, b|
        assert_equal answer.owners[a], answer.owners[b], "#{set.name}: shapes #{a} and #{b} overlap"
      end
    end
  end

  # A run of more than sixty-four shapes sorts their left edges a digit at a time
  # (IR::PlaceRun::MOST_INSERTION_SORTED), and they are grouped from the left whatever order they
  # are written in. Seventy shapes, no two with one left edge, crowded so that which ball takes in
  # which decides the groups.
  def test_more_than_sixty_four_shapes_are_grouped_the_same_whatever_order_they_are_written_in
    random = Random.new(14)
    radii = [1, 2, 12]
    shapes = (-120..120).to_a.sample(70, random: random).map do |left|
      radius = radii.sample(random: random)
      [left + radius, random.rand(-20..20), 40, radius]
    end
    written = [shapes, shapes.reverse, shapes.shuffle(random: Random.new(1))]
    sets = written.each_with_index.map { |list, k| PlaceOrderProgram.set("seventy shapes, order #{k}", *list) }
    run = VBlank::IR::Backends::Reference.new.run(PlaceOrderProgram.program(sets, most: shapes.length), max_steps: 10_000_000, frames: 1)

    assert_equal 1, run[:done]
    as_shapes = PlaceOrderProgram.answers(run, sets).zip(written).map do |answer, list|
      answer.groups.map { |group| group.map { shapes.index(list[_1]) }.sort }.sort
    end
    assert_operator as_shapes.first.length, :>, 1, "not all one group"
    assert_equal [as_shapes.first] * 3, as_shapes
  end

  private def overlapping(set)
    slack = SLACK * set.balls.flat_map { |ball| ball.first(3).zip(set.eye).map { (_1 - _2).abs } }.max
    set.balls.each_with_index.to_a.combination(2).filter_map do |(one, a), (other, b)|
      apart = Math.sqrt(one.first(3).zip(other.first(3)).sum { (_1 - _2)**2 })
      [a, b] if apart < one.last + other.last - slack
    end
  end
end
