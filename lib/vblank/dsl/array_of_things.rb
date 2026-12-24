# frozen_string_literal: true

module VBlank
  module DSL
    # Many things in an Array
    #
    # A game keeps many things of one kind, such as shots, enemies or sparks, in an Array. A
    # `Struct` gives each thing its fields, and `Array.new(capacity: 30)` says how many the Array
    # holds at most. Where the Struct says `drawn_as`, each thing is a sprite at its `x` and `y`,
    # and the Array has two words of VBlank's own, told here, beside Ruby's `<<`, `shift`,
    # `each`, `delete_if`, `size` and more. What one thing in it has, such as
    # Thing#move, is told with Thing.
    #
    # Such an Array is on the screen from where the game makes it, also when the game only reads it
    # to fill another one. Keep a table of starting places as plain numbers, in a Struct with no
    # `drawn_as`, or in a constant above the game that the game only reads. To draw such a table,
    # copy its things: `STARTS.map(&:dup)`.
    #
    # An Array of things drawn as sprites holds one kind of thing, so keep an Array for each kind.
    # Two Structs, or a Struct and its subclass, share one only where nothing tells them apart: the
    # same members, picture and widths, and no method, constant or module of its own in one that
    # the other lacks. A line then cannot ask a thing its class: give the Struct a field for its
    # kind. A thing that no such Array holds is not on the screen.
    #
    # `ArrayOfThings` is only the name of this page. A game writes `Array.new(capacity: 30)`, and
    # never the name.
    #
    # Say `blocked_by` before `game_loop`. Say `put_in_layer` there too, or inside `game_loop` to
    # move the things as the game plays.
    #
    # ```ruby picture=loop frames=260 hold=right:10-125,left:135-250,a:20-20,b:255-255
    # Guard = Struct.new(:x, :y) do
    #   drawn_as :guard
    # end
    #
    # VBlank.game "GUARDS", consoles: %i[gba] do
    #   screen :tiled
    #   layers :walking, :arches
    #   image(:guard, "#" => :red) do
    #     "########\n" * 8
    #   end
    #   image(:brick, "#" => :blue) do
    #     "########\n" * 8
    #   end
    #   tiles :wall, "#" => :brick,
    #                solid: ["#"]
    #   side = "#" + " " * 28 + "#"
    #   room = background :room, tiles: :wall,
    #                      map: [side] * 20
    #   guards = Array.new(capacity: 4)
    #   guards << Guard.new(8, 40)
    #   guards << Guard.new(8, 80)
    #   # they stop at the walls, and walk
    #   # under the arches
    #   guards.blocked_by room
    #   guards.put_in_layer :walking
    #   game_loop do
    #     guards.each do |g|
    #       g.move :right, by: 2 if held(:right)
    #       g.move :left, by: 2 if held(:left)
    #     end
    #     if pressed(:a)
    #       guards << Guard.new(8, 120)
    #     end
    #     if pressed(:b)
    #       guards.delete_if { |g| g.y > 100 }
    #     end
    #   end
    # end
    # ```
    #--
    # The build makes such an Array a pool (DSL::Pool, RubyCompiler::DrawnArray), so these words'
    # methods, and their comments, are the pool's. test/published_comments.rb puts them on this
    # page, and test/all/vblank/dsl/test_array_of_things.rb plays a game that writes each.
    #++
    module ArrayOfThings
    end
  end
end
