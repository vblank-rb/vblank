# frozen_string_literal: true

require "test_helper"

# A thing of a pool answers `thing.field` with the field of that name when the pool has one, as
# Ruby does: a call of a private method written with a receiver goes to `method_missing`, and the
# thing's `method_missing` hands over the field.
class TestPoolFieldNamedAsAPrivateMethod < Minitest::Test
  private def played(passes, &game)
    built = VBlank.game("PRIVATEFIELD", consoles: [game_console], plain_ruby: :compiled, &game)
    game_player.run(built.program(console: game_console), frames: passes)
  end

  def test_a_field_called_field_is_read_as_the_field
    run = played(2) do
      screen :bitmap
      seen = 0
      things = pool :thing, x: 0, field: 0, capacity: 2
      things.spawn x: 1, field: 5
      game_loop { things.each { |t| seen = t.field } }
    end

    assert_equal 5, run[:seen]
  end

  def test_a_field_called_field_is_read_through_a_lambda
    run = played(2) do
      screen :bitmap
      seen = 0
      read = ->(t) { t.field }
      things = pool :thing, x: 0, field: 0, capacity: 2
      things.spawn x: 1, field: 7
      game_loop { things.each { |t| seen = read.call(t) } }
    end

    assert_equal 7, run[:seen]
  end
end
