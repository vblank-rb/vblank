# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct of the game read whole: `[]` by a member's name or its place, `to_a`,
# `values`, `deconstruct`, `values_at` and `dig`. Each gives what the members hold as every pass
# ends, as Ruby does, for a Struct setup made and for one the game makes as it plays.
class TestStructReadWhole < Minitest::Test
  include RubyAnswers

  ReadPoint = Struct.new(:x, :y, :vy)

  private def answer_parts = [*super, "TestStructReadWhole::ReadPoint"]

  def test_members_read_by_name_and_place
    agrees("point[:x], point['y'], point[2], point[-1]", reads: %i[a b c d], passes: 3) do
      point = ReadPoint.new(1, 2, 3)
      a = b = c = d = 0
      game_loop do
        point.x += 1
        point.vy += 2
        a = point[:x]
        b = point["y"]
        c = point[2]
        d = point[-1]
      end
    end
  end

  def test_members_read_whole
    agrees("point.to_a, values, deconstruct, values_at, dig", reads: %i[a b c d e f], passes: 3) do
      point = ReadPoint.new(1, 2, 3)
      a = b = c = d = e = f = 0
      game_loop do
        point.x += 1
        a = point.to_a.first
        b = point.values.last
        c = point.deconstruct[1]
        d = point.values_at(0, 2).last
        e = point.dig(:x)
        f = point.to_a.sum
      end
    end
  end

  def test_members_walked_and_summed
    agrees("point.each, each_pair, sum, size", reads: %i[a b c d], passes: 3) do
      point = ReadPoint.new(1, 2, 3)
      a = b = c = d = 0
      game_loop do
        point.x += 1
        a = 0
        point.each { |field| a += field }
        b = 0
        point.each_pair { |name, field| b += field if name != :y }
        c = point.sum
        d = point.size
      end
    end
  end

  def test_members_of_a_struct_made_as_the_game_plays
    agrees("fresh[:y], fresh.to_a", reads: %i[a b], passes: 3) do
      n = 0
      a = b = 0
      game_loop do
        n += 1
        fresh = ReadPoint.new(n, n * 2, 5)
        a = fresh[:y]
        b = fresh.to_a.sum
      end
    end
  end

  def test_a_member_a_struct_does_not_have_stops_as_ruby_does
    refused("point[:z]", /no member .z. in struct/) do
      point = ReadPoint.new(1, 2, 3)
      game_loop do
        point[:z]
      end
    end
  end
end
