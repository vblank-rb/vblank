# frozen_string_literal: true

require "test_helper"

# A shape left turned one way keeps the sides it was last lit with. A timer's handler runs in the
# middle of whatever the game is doing, on a console but not on the interpreter, so what keeps a
# handler's drawing right is read from the program built.
class TestPlaceLight < Minitest::Test
  LIT = :"thing~lit"

  # The lit copy of a place with no shading has the place's own points: a second table of them,
  # and a second list for the corners of a face, would double what they take.
  def test_a_turned_box_keeps_no_table_of_points_of_its_own
    program = box_drawn(by_a_handler: false)

    own = program.walk.filter_map { |node| node.name if %i[table list_new].include?(node.kind) }
                 .grep(/#{LIT}/).map { |name| name.to_s.split("__").last }

    assert_equal %w[codes faces light_table seen slots], own.sort
  end

  # A handler can run part way through a line's lighting of a shape, and leave the sides half one
  # way and half another: a place it draws is lit again on every draw.
  def test_a_place_a_timers_handler_draws_is_lit_on_every_draw
    assert lit_on_every_draw?(box_drawn(by_a_handler: true))
    refute lit_on_every_draw?(box_drawn(by_a_handler: false))
  end

  private def lit_on_every_draw?(program)
    name = VBlank::IR::PlaceDrawing.name_of(LIT, :light)
    light = program.walk.find { |node| node.kind == :func && node.name == name }
    sides = VBlank::IR::PlaceDrawing.light_sides_routine_of(LIT)
    light.children.any? { |node| node.kind == :call && node.target == sides }
  end

  # A game drawing a turned box from its loop, or from a func a timer's handler calls.
  private def box_drawn(by_a_handler:)
    VBlank.game("LIGHT", consoles: %i[gba]) do
      screen :bitmap, tear_free: true
      place(:thing) { box size: 1.0, color: :red }
      eye = viewer :eye, at: [0.0, 0.0, -5.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      func :show do
        draw_place :thing, seen_by: eye, facing: spin.facing
      end
      beat = timer :beat, per_second: 30
      beat.on_tick { call :show } if by_a_handler
      game_loop do
        spin.turn :left, by: 3
        clear_screen :black
        call :show unless by_a_handler
      end
    end.program(console: :gba)
  end
end
