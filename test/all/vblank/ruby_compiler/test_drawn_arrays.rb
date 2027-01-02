# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "zlib"

# A drop drawn as a sprite at its x and y, falling by a method of its own.
DrawnDrop = Struct.new(:x, :y, :speed) do
  drawn_as :drop

  def fall = self.y += speed
end

# A spark drawn as a sprite that flickers between two pictures.
DrawnSpark = Struct.new(:x, :y, :life) do
  drawn_as frames: %i[spark_a spark_b], rate: 2
end

# A walker that faces the way it goes, in a layer of its own; facing left is facing right mirrored.
DrawnWalker = Struct.new(:x, :y, :step) do
  drawn_as facing: { right: :walker, up: :walker_up }, layer: :walkers
end

# A rider whose place is kept in 256ths of a pixel, in two bytes read with no sign, as a console's games keep one.
DrawnRider = Struct.new(:x, :y, :place) do
  drawn_as :drop
  narrow place: :unsigned_half, x: :half
end

# A floater that sinks by a fraction of a pixel a pass.
DrawnFloater = Struct.new(:x, :y, :sink) do
  drawn_as :drop
end

# A floater whose sink is kept in a byte, which cannot hold a fraction's raw number.
DrawnNarrowFloater = Struct.new(:x, :y, :sink) do
  drawn_as :drop
  narrow sink: :byte
end

# A floater with a field named as the byte the pool keeps beside a field that holds a whole number
# and a fraction.
DrawnClashFloater = Struct.new(:x, :y, :sink, :sink_kind) do
  drawn_as :drop
end

# A faller and a riser, drawn as two pictures: the answer key for the same Structs a game makes while setting up.
DrawnFaller = Struct.new(:x, :y, :speed) { drawn_as :drop }
DrawnRiser = Struct.new(:x, :y, :speed) { drawn_as :spark_a }
# A drop drawn in the walkers' layer.
DrawnLayeredDrop = Struct.new(:x, :y, :speed) { drawn_as :drop, layer: :walkers }

# A square drawn as one of two pictures, in front by a number of its own.
DrawnSquare = Struct.new(:x, :y, :near) do
  drawn_as facing: { red: :red_square, green: :green_square }

  # Its number worked out as the game plays, by a method with a test in it.
  def nearness
    return 0 if near < 2

    near * 10
  end

  alias_method :depth, :near

  include Comparable
  def <=>(number) = near <=> number
end

# A scene that puts a post and its drops in one draw order, and adds the drops in its update.
class DrawnOrderScene < VBlank::Scene
  def initialize
    @post = sprite(:post, at: [60, 100])
    @drops = Array.new(capacity: 2)
    draw_in_order(@post, @drops) { |thing| thing.y }
  end

  def update
    @drops << DrawnFaller.new(58, 90, 1) if @drops.empty?
    @drops.each { |drop| drop.y += drop.speed }
    @drops.delete_if { |drop| drop.y > 110 }
  end
end

# A scene whose drops come and go, the oldest taken out on every other pass, whether there is one
# or not.
class DrawnShiftScene < VBlank::Scene
  def initialize
    @drops = Array.new(capacity: 2)
    @drops << DrawnFaller.new(20, 40, 1)
    @passes = 0
  end

  def update
    @passes += 1
    take_oldest if @passes.odd?
    @drops << DrawnFaller.new(@passes * 8, 90, 1) if (@passes & 7) == 6
    @drops.each { |drop| drop.y += drop.speed }
  end

  def take_oldest
    @drops.shift
    @drops.shift
  end
end

# The same scene, asking whether there is one first.
class DrawnShiftAskedScene < DrawnShiftScene
  def take_oldest
    @drops.shift unless @drops.empty?
    @drops.shift unless @drops.empty?
  end
end

# The same scene, whose drops only a routine adds: the routine is built after the scene's setup.
class DrawnOrderRoutineScene < VBlank::Scene
  def initialize
    @post = sprite(:post, at: [60, 100])
    @drops = Array.new(capacity: 2)
    draw_in_order(@post, @drops) { |thing| thing.y }
    func(:add_drop) do
      @drops << DrawnFaller.new(58, 90, 1) if @drops.empty?
      @drops.each { |drop| drop.y += drop.speed }
      @drops.delete_if { |drop| drop.y > 110 }
    end
  end

  def update = call(:add_drop)
end

# A scene whose setup fills the Array its drops are drawn from, as DrawnOrderScene does on its
# first update.
class DrawnSetupFillScene < VBlank::Scene
  def initialize
    @post = sprite(:post, at: [60, 100])
    @drops = Array.new(capacity: 2)
    @drops << DrawnFaller.new(58, 90, 1)
    draw_in_order(@post, @drops) { |thing| thing.y }
  end

  def update
    @drops.each { |drop| drop.y += drop.speed }
    @drops.delete_if { |drop| drop.y > 110 }
  end
end

# The same, which only moves the things it was set up with: no line adds to the Array or takes
# from it.
class DrawnSetupWalkScene < VBlank::Scene
  def initialize
    @post = sprite(:post, at: [60, 100])
    @drops = Array.new(capacity: 2)
    @drops << DrawnFaller.new(58, 90, 1)
    draw_in_order(@post, @drops) { |thing| thing.y }
  end

  def update = @drops.each { |drop| drop.y += drop.speed }
end

# A scene whose setup puts three things in an Array that holds two.
class DrawnOverfilledScene < VBlank::Scene
  def initialize
    @drops = Array.new(capacity: 2)
    3.times { |at| @drops << DrawnFaller.new(10 * at, 90, 1) }
  end

  def update = @drops.each { |drop| drop.y += drop.speed }
end

# A scene whose setup puts a drop in its Array and keeps the same drop in a field of its own.
class DrawnHeldDropScene < VBlank::Scene
  attr_reader :hero

  def initialize
    @hero = DrawnFaller.new(58, 90, 1)
    @drops = Array.new(capacity: 2)
    @drops << @hero
  end

  def update = @drops.each { |drop| drop.y += drop.speed }
end

# A scene whose setup puts one drop in its Array twice.
class DrawnTwiceDropScene < VBlank::Scene
  def initialize
    one = DrawnFaller.new(58, 90, 1)
    @drops = Array.new(capacity: 2)
    @drops << one
    @drops << one
  end

  def update = @drops.each { |drop| drop.y += drop.speed }
end

# A part keeping drops drawn as sprites, which hands each to the block its caller gives.
class DrawnDropKeeper
  attr_reader :drops

  def initialize = @drops = Array.new(capacity: 2)
  def add(x) = @drops << DrawnDrop.new(x, 10, 1)

  def each_drop
    @drops.each { |drop| yield drop if drop.speed > 0 }
  end
end

# The Arrays of Structs drawn as sprites on the plain Ruby compiler (RubyCompiler::DrawnArray): each a pool, whose
# things show at their x and y. What the screen shows on every frame is held to the old front end, which keeps such an
# Array as a pool too (DSL::StructArray).
class TestDrawnArrays < Minitest::Test
  FACES_AND_BOXES_PICTURES = [
    4037736888, 1505236061, 517618835, 1673452828, 1816274346,
    3862019101, 3873805995, 2476093282, 3460420770, 2784926453,
    551400369, 677767994, 783049675, 2045184025
  ].freeze
  SPRITE_ASKS_PICTURES = [
    4037736888, 1505236061, 1033767538, 278267404, 2175838653,
    3074356084, 2788712301, 3643667890, 498859931, 1890431292,
    917598514, 3277909864, 651871528, 2171101143
  ].freeze

  # What the old front end showed on each frame of a game on the Advance, by test: a checksum of
  # the part of the picture every console shows (picture_checksum), so the Color, Genesis and
  # Super Nintendo are held to the same answer. A console that places its sprites before the wait
  # shows the pass just ended a frame earlier (assert_pictures_as_on_the_advance).
  OLD_FRONT_END_PICTURES = {
    test_things_drawn_where_setup_made_the_array: [
      4037736888, 3965177341, 3208039284, 2729508543, 3918594321,
      2913633443
    ],
    test_a_field_narrowed_to_an_unsigned_half: [
      4037736888, 1505236061, 1505236061, 1505236061, 1505236061,
      1505236061, 1505236061, 1505236061
    ],
    test_an_array_in_a_draw_order_that_nothing_is_added_to_draws_nothing: [
      4037736888, 1505236061, 1688123939, 2041600712, 2154754251,
      675848272, 2751229435, 3591573621
    ],
    test_a_walk_from_the_newest: [
      4037736888, 1505236061, 1017538489, 3094736637, 2439541261,
      1246042971, 1840200310, 1266078343, 3063416318, 867575983
    ],
    test_things_that_animate: [
      4037736888, 1505236061, 2432068512, 3084730960, 1505236061,
      1184902874, 1184902874, 1505236061
    ],
    test_things_put_in_a_draw_order_with_a_sprite: [
      4037736888, 1505236061, 3825019689, 779246924, 1020920335,
      1660836896, 3780324302, 2127880571, 2363224504, 3866578027,
      3541869615, 1846201250
    ],
    test_a_draw_order_whose_block_looks_sprites_up_in_a_hash: [
      4037736888, 1505236061, 3825019689, 779246924, 1020920335,
      1660836896, 3780324302, 2127880571, 4057784850, 428425843,
      2462263499, 1846201250
    ],
    test_things_put_in_a_draw_order_and_added_by_a_routine: [
      4037736888, 1505236061, 3825019689, 779246924, 1020920335,
      1660836896, 3780324302, 2127880571, 2363224504, 3866578027,
      3541869615, 1846201250
    ],
    test_a_field_that_holds_a_fraction: [
      4037736888, 1505236061, 2644576743, 3678630164, 1852049087,
      573068674, 4228637570, 822869157, 3437603126, 271335976
    ],
    test_routines_that_add_after_the_walk: [
      4037736888, 1505236061, 2355467727, 9341729, 2792040374,
      2698854156, 737604110, 3054446703, 3643615408, 3428414278
    ],
    test_questions_and_known_answers: [
      4037736888, 1505236061, 989247864, 2219202428, 4054224987,
      2039483312
    ],
    test_things_added_moved_and_taken_out: [
      4037736888, 1505236061, 4235941069, 1733236765, 3838826917,
      334315112, 4002602907, 4196027352, 3006457700, 2941781506,
      2467459770, 4263285181
    ],
    test_walks_with_a_place_and_that_answer_one_value: [
      4037736888, 1505236061, 3758184222, 1186993674, 2102676419,
      3268114876, 3958862241, 690891576, 3373016663, 499694187
    ]
  }.freeze

  include RubyAnswers

  def test_things_added_moved_and_taken_out
    same_as_old_front_end(12) do
      drops = Array.new(capacity: 4)
      n = 0
      game_loop do
        n += 1
        drops.shift if drops.size == 4
        drops << DrawnDrop.new(n * 9, 0, (n % 3) + 1)
        drops.each(&:fall)
        drops.delete_if { |drop| drop.y > 20 }
      end
    end
  end

  def test_walks_with_a_place_and_that_answer_one_value
    same_as_old_front_end(10) do
      drops = Array.new(capacity: 6)
      n = 0
      game_loop do
        n += 1
        drops << DrawnDrop.new(n * 7, n, 1) if drops.size < 5
        drops.each_with_index { |drop, at| drop.x += at }
        drops.each { |drop| drop.y += 30 if drop.y == 3 } if drops.any? { |drop| drop.y > 2 }
        drops.clear if drops.count { |drop| drop.y > 40 } > 1
        drops.reject! { |drop| drop.x > 100 }
      end
    end
  end

  def test_things_that_animate
    same_as_old_front_end(8) do
      sparks = Array.new(capacity: 3)
      n = 0
      game_loop do
        n += 1
        sparks << DrawnSpark.new(n * 20, 40, 3) if sparks.empty?
        sparks.each { |spark| spark.life -= 1 }
        sparks.delete_if { |spark| spark.life.zero? }
      end
    end
  end

  # A thing's own verbs, which its Struct does not have: facing, its box against a sprite's, the screen's edges.
  def test_things_face_and_ask_their_boxes
    things_ask_their_boxes(14, FACES_AND_BOXES_PICTURES) do |post|
      walkers = Array.new(capacity: 3)
      n = 0
      game_loop do
        n += 1
        walkers << DrawnWalker.new(150 + (n * 10), 130, -8) if walkers.size < 3
        walkers.each do |walker|
          walker.x += walker.step
          if walker.step.negative?
            walker.face :left
          else
            walker.face :right
          end
          walker.face :up if walker.overlaps?(post)
          walker.step = 8 if walker.x < 40
        end
        walkers.delete_if(&:off_screen?)
      end
    end
  end

  # A sprite asks its box against a thing's, where the thing is handed to it (`post.overlaps?(walker)`).
  def test_a_sprite_asks_its_box_against_a_thing
    things_ask_their_boxes(14, SPRITE_ASKS_PICTURES) do |post|
      walkers = Array.new(capacity: 3)
      n = 0
      game_loop do
        n += 1
        walkers << DrawnWalker.new(150 + (n * 10), 130, -8) if walkers.size < 3
        walkers.each do |walker|
          walker.x += walker.step
          walker.face :up if post.overlaps?(walker)
          walker.step = 8 if walker.x < 40
        end
        walkers.delete_if(&:off_screen?)
      end
    end
  end

  # Setup puts the Array in a draw order with a sprite before the game adds any thing to it.
  def test_things_put_in_a_draw_order_with_a_sprite
    same_as_old_front_end(12) do |post|
      walkers = Array.new(capacity: 4)
      draw_in_order(post, walkers) { |thing| thing.y }
      n = 0
      game_loop do
        n += 1
        walkers << DrawnWalker.new(59 + (n % 3), 120 + n, 1) if walkers.size < 4
        walkers.each { |walker| walker.y += walker.step }
        walkers.delete_if { |walker| walker.y > 150 }
      end
    end
  end

  # An Array in a draw order that the game never adds to has nothing to draw, as in Ruby: the order is the sprite's
  # alone, and a second Array that is added to still takes its place in it.
  def test_an_array_in_a_draw_order_that_nothing_is_added_to_draws_nothing
    same_as_old_front_end(8) do |post|
      never = Array.new(capacity: 4)
      walkers = Array.new(capacity: 4)
      draw_in_order(post, never, walkers) { |thing| thing.y }
      n = 0
      game_loop do
        n += 1
        post.x += 1
        walkers << DrawnWalker.new(59 + n, 120 + n, 1) if walkers.empty?
      end
    end
  end

  # ...and an order left with a sprite alone has nothing to put in turn, which is not a mistake of the game's.
  def test_a_draw_order_of_a_sprite_and_an_array_nothing_is_added_to_builds
    built_program(:compiled) do
      post = TestDrawnArrays.drawn_screen(self)
      never = Array.new(capacity: 4)
      draw_in_order(post, never) { |thing| thing.y }
      game_loop { post.x += 1 }
    end
  end

  # One Array given alone holds several things, which are put in order among themselves. The red
  # one is added first, so with no order it is in front (a pool's older thing), and the green one
  # is nearer and lower.
  def test_one_array_alone_is_put_in_order
    asked = { none: nil, by_the_box: ->(game, squares) { game.draw_in_order(squares) },
              by_a_field: ->(game, squares) { game.draw_in_order(squares, &:near) } }
    shown = asked.transform_values { |order| two_squares_shown(order).last }

    red, green = %i[red green].map { |name| VBlank::Graphics::Color.resolve(name) }
    assert_equal({ none: red, by_the_box: green, by_a_field: green }, shown)
  end

  # A block written `&:name` is the block `{ |thing| thing.name }`, a method of the Struct with
  # game code in it too.
  def test_an_order_by_a_name_is_the_order_by_the_block_written_out
    field = two_squares_shown(->(game, squares) { game.draw_in_order(squares) { |square| square.near } })
    assert_equal field, two_squares_shown(->(game, squares) { game.draw_in_order(squares, &:near) })

    worked_out = two_squares_shown(->(game, squares) { game.draw_in_order(squares) { |square| square.nearness } })
    assert_equal worked_out, two_squares_shown(->(game, squares) { game.draw_in_order(squares, &:nearness) })
    assert_equal VBlank::Graphics::Color.resolve(:green), worked_out.last

    chosen = ->(game, squares) { game.draw_in_order(squares) { |square| square.near < 2 ? 0 : square.near * 10 } }
    assert_equal worked_out, two_squares_shown(chosen)
  end

  # A block asks a thing of an Array for the edges of its box as it asks a sprite, beside its
  # fields and methods: the verb's own example. The red square stands higher and further left.
  def test_an_order_by_the_edges_of_an_arrays_things
    red, green = %i[red green].map { |name| VBlank::Graphics::Color.resolve(name) }
    by_bottom = ->(game, squares) { game.draw_in_order(squares) { |thing| thing.bottom - (thing.near * 100) } }
    by_method = ->(game, squares) { game.draw_in_order(squares) { |thing| thing.bottom - (thing.nearness * 10) } }
    by_the_rest = ->(game, squares) { game.draw_in_order(squares) { |thing| 500 - thing.left - thing.top - thing.right } }

    shown = [by_bottom, by_method, by_the_rest].map { |order| two_squares_shown(order).last }

    assert_equal [red, red, red], shown
    assert_equal green, two_squares_shown(->(game, squares) { game.draw_in_order(squares) { |thing| thing.bottom } }).last
  end

  # What Ruby's Struct answers about a field by another name, the block can ask too.
  def test_an_order_by_a_field_asked_as_ruby_asks_it
    plain = two_squares_shown(->(game, squares) { game.draw_in_order(squares) { |thing| thing.near } })
    asked = { by_name: ->(game, squares) { game.draw_in_order(squares) { |thing| thing[:near] } },
              by_place: ->(game, squares) { game.draw_in_order(squares) { |thing| thing[2] } },
              by_dig: ->(game, squares) { game.draw_in_order(squares) { |thing| thing.dig(:near) } },
              by_alias: ->(game, squares) { game.draw_in_order(squares) { |thing| thing.depth } },
              by_compare: ->(game, squares) { game.draw_in_order(squares) { |thing| thing > -1 ? thing.near : 0 } } }

    assert_equal(asked.keys.to_h { |name| [name, plain] }, asked.transform_values { |order| two_squares_shown(order) })
  end

  # The method is worked out where each Array's things are drawn and nowhere else. It is also
  # worked out once before that, to see which kind of number it gives, and none of that is kept:
  # it would lie after the game loop, never run, taking room in the cartridge.
  def test_an_orders_method_is_written_once_for_each_array
    program = built_program(:compiled) do
      screen :tiled
      image(:red_square, "#" => :red) { (["#" * 16] * 16).join("\n") }
      image(:green_square, "#" => :green) { (["#" * 16] * 16).join("\n") }
      near = Array.new(capacity: 2)
      far = Array.new(capacity: 2)
      draw_in_order(near, far, &:nearness)
      game_loop do
        near << DrawnSquare.new(8, 8, 2) if near.empty?
        far << DrawnSquare.new(16, 16, 3) if far.empty?
      end
    end

    tens = program.walk.count { |node| node.kind == :binop && node.op == :* && node.rhs.kind == :int && node.rhs.value == 10 }
    assert_equal 2, tens
  end

  # A sprite and an Array in one order, by a name both answer: the drops come down past the
  # sprite, and the two trade places.
  def test_a_sprite_and_an_array_are_ordered_by_a_name
    screens = [->(game, post, drops) { game.draw_in_order(post, drops) { |thing| thing.y } },
               ->(game, post, drops) { game.draw_in_order(post, drops, &:y) }].map do |order|
      compiled_screens(30) do
        post = sprite(:spark_b, at: [64, 100])
        drops = Array.new(capacity: 2)
        order.call(self, post, drops)
        game_loop do
          drops << DrawnDrop.new(60, 84, 2) if drops.empty?
          drops.each { |drop| drop.y += drop.speed }
        end
      end
    end

    assert_equal screens.first, screens.last
  end

  # An Array that can hold one thing has nothing to put in order, which is no mistake of the game's.
  def test_a_draw_order_of_an_array_of_one_builds
    built_program(:compiled) do
      TestDrawnArrays.drawn_screen(self)
      one = Array.new(capacity: 1)
      draw_in_order(one, &:y)
      game_loop { one << DrawnDrop.new(1, 2, 1) if one.empty? }
    end
  end

  # Sprites declared later are drawn in front, and the Array's things stand where setup made the Array: behind the
  # cover made after it.
  def test_things_drawn_where_setup_made_the_array
    same_as_old_front_end(6) do
      drops = Array.new(capacity: 2)
      cover = sprite(:spark_b, at: [64, 100])
      n = 0
      game_loop do
        n += 1
        drops << DrawnDrop.new(56 + n, 96, 1) if drops.empty?
        drops.each { |drop| drop.x += drop.speed }
        cover.x += 1
      end
    end
  end

  # An Array setup makes inside a layer's block stands in that layer, behind the cover made after it there, as a
  # Struct drawn in that layer does. The old front end reads no Array made in a layer's block.
  def test_things_drawn_in_the_layer_setup_made_the_array_in
    game = lambda do |kind, made|
      drops = made.call
      cover = layer(:walkers) { sprite(:spark_b, at: [64, 100]) }
      n = 0
      game_loop do
        n += 1
        drops << kind.new(56 + n, 96, 1) if drops.empty?
        drops.each { |drop| drop.x += drop.speed }
        cover.x += 1
      end
    end
    in_block = compiled_screens(6) { instance_exec(DrawnDrop, proc { layer(:walkers) { Array.new(capacity: 2) } }, &game) }
    in_struct = compiled_screens(6) { instance_exec(DrawnLayeredDrop, proc { Array.new(capacity: 2) }, &game) }
    assert_equal in_struct, in_block
  end

  # A draw order in one layer leaves what stands in a layer in front of it in front, however the things were declared.
  def test_things_in_a_front_layer_stay_over_a_draw_order_in_a_layer_behind
    program = built_program(:compiled) do
      screen :tiled
      layers :back, :front
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      image(:spark_a, "#" => :yellow) { Minitest::Test::SOLID_TILE }
      image(:post, "#" => :green) { Minitest::Test::SOLID_TILE }
      fronts = layer(:front) { Array.new(capacity: 1) }
      post = layer(:back) { sprite(:post, at: [60, 100]) }
      backs = layer(:back) { Array.new(capacity: 1) }
      draw_in_order(post, backs) { |thing| thing.y }
      game_loop do
        fronts << DrawnDrop.new(60, 100, 0) if fronts.empty?
        backs << DrawnRiser.new(60, 100, 0) if backs.empty?
      end
    end
    player = game_player
    seen = nil
    player.each_vblank { seen = player.screen.pixel(62, 102) }
    player.run(program, frames: 6)
    assert_equal VBlank::Graphics::Color.resolve(:white), seen
  end

  # Every thing of the Array is put in the layer the game picks, as a pool's things are (Pool#put_in_layer): behind
  # the scenery while the number picks the back layer, then in front of it.
  def test_things_put_in_the_layer_the_game_picks
    program = built_program(:compiled) do
      screen :tiled
      layers :back, :scenery, :front
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :walls, "#" => :wall
      layer(:scenery) { background :wall_bg, tiles: :walls, map: Array.new(20) { "#" * 30 } }
      drops = layer(:back) { Array.new(capacity: 2) }
      up = 0
      n = 0
      game_loop do
        n += 1
        drops << DrawnDrop.new(60, 100, 0) if drops.empty?
        up = 1 if n >= 4
        if up == 0
          drops.put_in_layer :back
        else
          drops.put_in_layer %i[back front], showing: up
        end
      end
    end
    seen = []
    player = game_player
    player.each_vblank { seen << player.screen.pixel(62, 102) }
    player.run(program, frames: 8)
    white, red = %i[white red].map { |name| VBlank::Graphics::Color.resolve(name) }
    assert_equal [red, white], [seen[2], seen[7]]
  end

  # An Array made to be drawn that nothing adds to has no thing to move: put in a layer, walked from either end and
  # emptied, it shows what the same game without those lines shows.
  def test_an_array_nothing_adds_to_put_in_a_layer
    game = lambda do |asked|
      drops = Array.new(capacity: 2)
      n = 0
      game_loop do
        n += 1
        if asked
          drops.put_in_layer :walkers
          drops.reverse_each { |drop| drop.y += 1 }
        end
        drops.each { |drop| drop.y += 1 }
        drops.clear if n == 3
      end
    end
    assert_equal compiled_screens(4) { instance_exec(false, &game) }, compiled_screens(4) { instance_exec(true, &game) }
  end

  # A method of the game's own hands each thing to the block it is given, as a walk of the Array hands it.
  def test_things_handed_to_a_block_by_a_method_of_the_game_s_own
    game = lambda do |by_yield|
      keeper = DrawnDropKeeper.new
      game_loop do
        keeper.add(40) if keeper.drops.empty?
        if by_yield
          keeper.each_drop { |drop| drop.y += drop.speed }
        else
          keeper.drops.each { |drop| drop.y += drop.speed if drop.speed > 0 }
        end
      end
    end
    yielded = compiled_screens(5) { instance_exec(true, &game) }
    refute_equal yielded[1], yielded.last, "the drop moves"
    assert_equal compiled_screens(5) { instance_exec(false, &game) }, yielded
  end

  # A walk from the newest thing to the oldest: the first that finds a place free takes it, so the order shows.
  def test_a_walk_from_the_newest
    same_as_old_front_end(10) do
      drops = Array.new(capacity: 4)
      n = 0
      game_loop do
        n += 1
        drops << DrawnDrop.new(n * 20, 10, 1) if drops.size < 4
        taken = 0
        drops.reverse_each do |drop|
          if taken == 0 && drop.y < 40
            drop.y += 9
            taken = 1
          end
        end
      end
    end
  end

  # Setup puts the Array in a draw order, and only a routine adds to it: a routine is built after the game loop.
  def test_things_put_in_a_draw_order_and_added_by_a_routine
    same_as_old_front_end(12) do |post|
      walkers = Array.new(capacity: 4)
      draw_in_order(post, walkers) { |thing| thing.y }
      n = 0
      func(:walk) do
        n += 1
        walkers << DrawnWalker.new(59 + (n % 3), 120 + n, 1) if walkers.size < 4
        walkers.each { |walker| walker.y += walker.step }
        walkers.delete_if { |walker| walker.y > 150 }
      end
      game_loop { call :walk }
    end
  end

  # A scene's draw order of a sprite it made and an Array it made, which only a routine adds to: the Array's things are
  # the scene's, as the sprite is, and show as they do where the scene's update adds them.
  def test_things_of_a_scene_class_put_in_a_draw_order_and_added_by_a_routine
    added_by_update = scene_screens { play = scene(DrawnOrderScene); game_loop { play.update } }
    added_by_routine = scene_screens { play = scene(DrawnOrderRoutineScene); game_loop { play.update } }

    assert_operator added_by_update.uniq.size, :>, 1, "the picture never changes"
    assert_equal added_by_update, added_by_routine
  end

  # A scene class that fills the Array its drops are drawn from in `initialize` shows them from
  # the first frame, as the same scene filling it on its first update does.
  def test_a_scene_class_filling_a_drawn_array_in_its_setup
    filled_in_setup = scene_screens { play = scene(DrawnSetupFillScene); game_loop { play.update } }
    filled_in_update = scene_screens { play = scene(DrawnOrderScene); game_loop { play.update } }

    assert_operator filled_in_setup.uniq.size, :>, 1, "the picture never changes"
    assert_equal filled_in_update, filled_in_setup
  end

  # The same where no line adds to the Array or takes from it, so nothing in the game's code says
  # it is a pool.
  def test_a_scene_class_that_only_moves_the_drawn_things_its_setup_made
    walked = scene_screens { play = scene(DrawnSetupWalkScene); game_loop { play.update } }
    kept = scene_screens { play = scene(DrawnSetupFillScene); game_loop { play.update } }

    assert_operator walked.uniq.size, :>, 1, "the picture never changes"
    assert_equal kept.first(8), walked.first(8)
  end

  # More things put in the Array by setup than its capacity holds are refused by name, not built
  # short.
  def test_a_drawn_array_filled_past_its_capacity_in_setup_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      scene_screens do
        play = scene(DrawnOverfilledScene)
        game_loop { play.update }
      end
    end

    assert_includes error.message, "capacity"
  end

  # A thing of a drawn Array is its slot, so setup's thing that another place holds too, or that
  # is put in twice, is refused by name: a thing must be new on the line that adds it.
  def test_a_drawn_array_filled_with_a_thing_another_place_holds_is_refused
    [DrawnHeldDropScene, DrawnTwiceDropScene].each do |scene_class|
      error = assert_raises(VBlank::RubyCompiler::Refused) do
        scene_screens do
          play = scene(scene_class)
          game_loop { play.update }
        end
      end

      assert_includes error.message, "new on the line that adds it"
    end
  end

  # The questions every Array answers, and a block whose answer the build knows.
  def test_questions_and_known_answers
    same_as_old_front_end(6) do
      drops = Array.new(capacity: 3)
      n = 0
      game_loop do
        n += 1
        drops << DrawnDrop.new(n * 30, 10, 1) if drops.size < 3 && !drops.nil?
        drops.each(&:fall)
        drops.delete_if { false }
        drops.clear if n == 5 && drops.size == 3
      end
    end
  end

  # A routine that adds to the Array, called after its walk, as Super Bomberman makes its enemies; and one that does
  # not touch the Array, called inside the walk.
  def test_routines_that_add_after_the_walk
    same_as_old_front_end(10) do
      drops = Array.new(capacity: 4)
      n = 0
      func(:make) { drops << DrawnDrop.new(n * 20, 0, 2) if drops.size < 4 }
      func(:count) { n += 1 }
      game_loop do
        drops.each do |drop|
          drop.fall
          call :count
        end
        call :make
        drops.delete_if { |drop| drop.y > 30 }
      end
    end
  end

  # A field kept in two bytes with no sign holds up to 65535: 50000 is no negative number there.
  def test_a_field_narrowed_to_an_unsigned_half
    same_as_old_front_end(8) do
      riders = Array.new(capacity: 2)
      game_loop do
        riders << DrawnRider.new(0, 60, 50_000) if riders.empty?
        riders.each do |rider|
          rider.place = (rider.place + 512) & 0xFFFF
          rider.x = rider.place >> 8
        end
      end
    end
  end

  def test_a_field_that_holds_a_fraction
    same_as_old_front_end(10) do
      floaters = Array.new(capacity: 3)
      n = 0
      game_loop do
        n += 1
        floaters << DrawnFloater.new(n * 30, 0.0, 1.5) if floaters.size < 3
        floaters.each { |floater| floater.y += floater.sink }
      end
    end
  end

  # A place kept with a fraction is drawn at its whole number of pixels.
  def test_a_thing_whose_place_holds_a_fraction_is_drawn_at_its_whole_part
    program = built_program(:compiled) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 1)
      game_loop do
        floaters << DrawnFloater.new(40, 10.0, 1.5) if floaters.empty?
        floaters.each { |floater| floater.y += floater.sink }
      end
    end
    screen = game_player.run(program, frames: 6).screen
    white = VBlank::Graphics::Color.resolve(:white)
    rows = (0...160).select { |y| screen.pixel(44, y) == white }
    refute_empty rows, "the floater is not on the screen"
    assert_includes 10..20, rows.first, "the floater's top"
  end

  # A place given a whole number and a fraction is drawn at its whole part, the pixel a fraction
  # falls in.
  def test_a_thing_whose_place_holds_a_whole_number_then_a_fraction_is_drawn_at_its_whole_part
    [[20.5, 10], [10, 20.5]].each do |first, later|
      program = built_program(:compiled) do
        TestDrawnArrays.drawn_screen(self)
        floaters = Array.new(capacity: 1)
        n = 0
        game_loop do
          n += 1
          floaters << DrawnFloater.new(40, first, 1) if floaters.empty?
          floaters.each { |floater| floater.y = later if n == 2 }
        end
      end
      screen = game_player.run(program, frames: 6).screen
      white = VBlank::Graphics::Color.resolve(:white)
      rows = (0...160).select { |y| screen.pixel(44, y) == white }
      assert_equal later.floor, rows.first, "a thing at #{later} after #{first} is drawn at its whole part"
    end
  end

  # The same where the place is the sideways one.
  def test_a_thing_whose_x_holds_a_whole_number_then_a_fraction_is_drawn_at_its_whole_part
    [[20.5, 30], [30, 20.5]].each do |first, later|
      program = built_program(:compiled) do
        TestDrawnArrays.drawn_screen(self)
        floaters = Array.new(capacity: 1)
        n = 0
        game_loop do
          n += 1
          floaters << DrawnFloater.new(first, 40, 1) if floaters.empty?
          floaters.each { |floater| floater.x = later if n == 2 }
        end
      end
      screen = game_player.run(program, frames: 6).screen
      white = VBlank::Graphics::Color.resolve(:white)
      columns = (0...described_game_console.screen_width).select { |x| screen.pixel(x, 44) == white }
      assert_equal later.floor, columns.first, "a thing at x #{later} after #{first} is drawn at its whole part"
    end
  end

  # The verbs a thing has read a place that holds whole numbers beside fractions by its whole part,
  # as they do for one that only holds fractions: its edges, its box against a sprite's, and its
  # moves.
  def test_a_thing_whose_x_holds_a_whole_number_then_a_fraction_keeps_its_edges
    columns = columns_of_floater_after(6) do |floaters, n|
      floaters << DrawnFloater.new(100, 40.0, 0.0) if floaters.empty? && n == 1
      floaters.each { |floater| floater.x = 100.5 if n == 2 }
      floaters.delete_if(&:off_screen?)
    end
    assert_equal 100, columns.first, "the floater is still on the screen, at its whole part"
  end

  def test_a_thing_whose_x_holds_a_whole_number_then_a_fraction_moves_by_whole_steps
    columns = columns_of_floater_after(6) do |floaters, n|
      floaters << DrawnFloater.new(10, 40.0, 0.0) if floaters.empty?
      floaters.each do |floater|
        floater.x = 100.5 if n == 2
        floater.move :right, by: 4 if n == 3
      end
    end
    assert_equal 104, columns.first
  end

  def test_a_thing_whose_x_holds_a_whole_number_then_a_fraction_clamps_to_the_screen
    columns = columns_of_floater_after(6) do |floaters, n|
      floaters << DrawnFloater.new(10, 40.0, 0.0) if floaters.empty?
      floaters.each do |floater|
        floater.x = 500.5 if n == 2 # past the right edge of the widest console
        floater.clamp_to_screen
      end
    end
    assert_equal described_game_console.screen_width - 8, columns.first, "held to the console's own screen"
  end

  # A sprite's box against a thing's whose x was a whole number and then a fraction answers as it
  # does where x only ever held fractions.
  def test_a_sprite_asks_its_box_against_a_thing_whose_x_holds_a_whole_number_then_a_fraction
    hits_for = lambda do |first|
      program = built_program(:compiled) do
        post = TestDrawnArrays.drawn_screen(self)
        walkers = Array.new(capacity: 2)
        hits = 0
        n = 0
        game_loop do
          n += 1
          walkers << DrawnWalker.new(first, 130, 0) if walkers.empty?
          walkers.each { |walker| walker.x = 60.5 if n == 2 }
          walkers.each { |walker| hits += 1 if post.overlaps?(walker) }
        end
      end
      game_player.run(program, frames: 6)[:hits]
    end
    assert_operator hits_for.call(200.0), :>, 0
    assert_equal hits_for.call(200.0), hits_for.call(200)
  end

  # The first columns of the white floater after +frames+, which +block+ plays with the Array and
  # the pass.
  def columns_of_floater_after(frames, &block)
    program = built_program(:compiled, console: game_console) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 2)
      n = 0
      game_loop do
        n += 1
        block.call(floaters, n)
      end
    end
    screen = game_player.run(program, frames: frames).screen
    white = VBlank::Graphics::Color.resolve(:white)
    (0...described_game_console.screen_width).select { |x| screen.pixel(x, 44) == white }
  end

  # A place below nought with a fraction is drawn in the pixel it falls in: -0.5 is in the pixel at -1, so an 8-row
  # picture shows its rows down to 6, not 7.
  def test_a_thing_at_a_fraction_below_nought_is_drawn_in_the_pixel_it_falls_in
    program = built_program(:compiled) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 1)
      game_loop do
        floaters << DrawnFloater.new(40, -0.5, 0.0) if floaters.empty?
        floaters.each { |floater| floater.y += floater.sink }
      end
    end
    screen = game_player.run(program, frames: 4).screen
    white = VBlank::Graphics::Color.resolve(:white)
    rows = (0...160).select { |y| screen.pixel(44, y) == white }
    assert_equal (0..6).to_a, rows, "the rows the floater shows"
  end

  # Super Bomberman's order: sprites set apart by a Hash keyed by the sprite, every other thing by a field.
  def test_a_draw_order_whose_block_looks_sprites_up_in_a_hash
    same_as_old_front_end(12) do |post|
      walkers = Array.new(capacity: 4)
      tops = { post => 3 }.compare_by_identity
      draw_in_order(post, walkers) do |thing|
        if tops.key?(thing)
          thing.y - tops.fetch(thing)
        else
          thing.y
        end
      end
      n = 0
      game_loop do
        n += 1
        walkers << DrawnWalker.new(59 + (n % 3), 120 + n, 1) if walkers.size < 4
        walkers.each { |walker| walker.y += walker.step }
        walkers.delete_if { |walker| walker.y > 150 }
      end
    end
  end

  # A Struct setup makes while it builds, named by the game with Ruby's `set_temporary_name` rather than a constant, as a
  # game whose pictures come from data makes one for each Array: each is found again in the build that follows.
  # The old front end makes no pool of such a Struct, so the answer key is the same game with each Struct a constant.
  def test_structs_setup_makes_and_names_each_drawn_by_an_array
    made = lambda do |name, picture|
      Struct.new(:x, :y, :speed) { drawn_as picture }.tap { |kind| kind.set_temporary_name("Drawn(#{name})") }
    end
    game = lambda do |drops, sparks|
      falling = Array.new(capacity: 3)
      rising = Array.new(capacity: 3)
      n = 0
      game_loop do
        n += 1
        falling << drops.new(n * 20, 0, 2) if falling.size < 3
        rising << sparks.new(n * 20, 100, -3) if rising.size < 3
        falling.each { |drop| drop.y += drop.speed }
        rising.each { |spark| spark.y += spark.speed }
      end
    end
    named = compiled_screens(10) { instance_exec(made.call(:drops, :drop), made.call(:sparks, :spark_a), &game) }
    constants = compiled_screens(10) { instance_exec(DrawnFaller, DrawnRiser, &game) }
    assert_operator named.uniq.size, :>, 1, "the picture never changes"
    assert_equal constants, named
  end

  REFUSED = {
    "a whole number beside a fraction in a narrowed field of a drawn thing" => [/The field `sink` of a DrawnNarrowFloater drawn as a sprite, given whole numbers beside fractions/,
                                                                                 proc { |_post| floaters = Array.new(capacity: 2); n = 0; game_loop { n += 1; floaters << DrawnNarrowFloater.new(1, 2, 1) if floaters.empty?; floaters.each { |floater| floater.sink = n.odd? ? 1 : 1.5 } } }],
    "a thing kept past the pass, in a choice among objects" => [/A DrawnDrop of an Array drawn as sprites, kept in a place that lasts past the pass/,
                                                                proc { |_post| drops = Array.new(capacity: 2); @kept = nil; @other = DrawnFaller.new(1, 2, 3); game_loop { drops << DrawnDrop.new(1, 2, 1); drops.each { |drop| @kept = drop }; @kept = @other if drops.empty? } }],
    "another method" => [/`max` on the Array `drops` of things drawn as sprites/,
                         proc { |_post| drops = Array.new(capacity: 2); a = 0; game_loop { drops << DrawnDrop.new(1, 2, 1); a = drops.max.x } }],
    "another walk" => [/`each_slice` on the Array `drops` of things drawn as sprites/,
                       proc { |_post| drops = Array.new(capacity: 2); game_loop { drops << DrawnDrop.new(1, 2, 1); drops.each_slice(2) { |pair| pair.size } } }],
    # Ruby's walk goes by place and asks the size each round: it walks a thing added during it, and passes over the one
    # after a thing shifted out. The pool walks the things it had when it began.
    "a clear inside its own walk" => [/`clear` on the Array `drops` of things drawn as sprites, inside a walk of it/,
                                      proc { |_post| drops = Array.new(capacity: 4); game_loop { drops << DrawnDrop.new(1, 2, 1) if drops.empty?; drops.each { |drop| drops.clear; drops << DrawnDrop.new(drop.x + 1, 2, 1) } } }],
    "a break in a delete_if" => [/`break` in a block that takes things out of an Array drawn as sprites/,
                                 proc { |_post| drops = Array.new(capacity: 4); game_loop { drops << DrawnDrop.new(1, 2, 1) if drops.empty?; drops.delete_if { |drop| break if drop.x > 0 } } }],
    "a next in a delete_if" => [/`next` in a block that takes things out of an Array drawn as sprites/,
                                proc { |_post| drops = Array.new(capacity: 4); game_loop { drops << DrawnDrop.new(1, 2, 1) if drops.empty?; drops.delete_if { |drop| next true if drop.x > 0 } } }],
    "a shift inside its own walk" => [/`shift` on the Array `drops` of things drawn as sprites, inside a walk of it/,
                                      proc { |_post| drops = Array.new(capacity: 4); game_loop { drops << DrawnDrop.new(1, 2, 1); drops.each { |drop| drops.shift if drop.x > 0 } } }],
    "a delete_if inside its own walk" => [/`delete_if` on the Array `drops` of things drawn as sprites, inside a walk of it/,
                                          proc { |_post| drops = Array.new(capacity: 4); game_loop { drops << DrawnDrop.new(1, 2, 1); drops.each { |_drop| drops.delete_if { |each| each.y > 3 } } } }],
    "a routine that adds, called inside the walk" => [/`call :grow`, inside a walk of the Array `drops` of things drawn as sprites, of a routine that adds to it or takes from it/,
                                                       proc { |_post| drops = Array.new(capacity: 4); func(:grow) { drops << DrawnDrop.new(1, 2, 1) if drops.size < 3 }; game_loop { call :grow if drops.empty?; drops.each { |_drop| call :grow } } }],
    "a routine that shifts, through another, inside the walk" => [/`call :outer`, inside a walk of the Array `drops`/,
                                                                   proc { |_post| drops = Array.new(capacity: 4); func(:inner) { drops.shift }; func(:outer) { call :inner }; game_loop { drops << DrawnDrop.new(1, 2, 1); drops.each { |drop| call :outer if drop.x > 5 } } }],
    "the answer of reject!" => [/The answer of `reject!`/,
                                proc { |_post| drops = Array.new(capacity: 2); a = 0; game_loop { drops << DrawnDrop.new(1, 2, 1); a = 1 if drops.reject! { |drop| drop.y > 3 } } }]
  }.freeze

  # What a field of fractions keeps where the game gives it a whole number, a fraction, or a place
  # that holds either: Ruby's field holds the Integer or the Float it was given, so `3 / 4` rounds
  # down and `3.0 / 4` does not.
  DRAWN_SINK_ANSWERS = %i[halves wholes rounded exact].freeze

  # A place that holds a whole number on one pass and a fraction on another, given to a field of
  # fractions.
  def test_a_field_of_fractions_given_a_place_that_holds_a_whole_number_then_a_fraction
    agrees("floater.sink = given, whole number then fraction", reads: DRAWN_SINK_ANSWERS, passes: 6, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 2)
      given = 2
      halves = wholes = rounded = exact = 0
      n = 0
      game_loop do
        n += 1
        given = n.odd? ? 2 : 0.5
        floaters << DrawnFloater.new(1, 2.0, 0.5) if floaters.empty?
        floaters.each do |floater|
          floater.sink = given
          halves += 1 if floater.sink == 0.5
          wholes += 1 if floater.sink == 2
          rounded += 1 if floater.sink / 4 == 0
          exact += 1 if floater.sink / 4 == 0.125
        end
      end
    end
  end

  # A whole number, then a fraction, given in turn to a field that was made with a fraction.
  def test_a_field_of_fractions_given_a_whole_number_then_a_fraction
    agrees("floater.sink = 3, then 1.5", reads: DRAWN_SINK_ANSWERS, passes: 6, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 2)
      halves = wholes = rounded = exact = 0
      n = 0
      game_loop do
        n += 1
        floaters << DrawnFloater.new(1, 2.0, 0.5) if floaters.empty?
        floaters.each do |floater|
          floater.sink = 3 if n == 2
          floater.sink = 1.5 if n == 4
          halves += 1 if floater.sink == 1.5
          wholes += 1 if floater.sink == 3
          rounded += 1 if floater.sink / 4 == 0
          exact += 1 if floater.sink / 4 == 0.375
        end
      end
    end
  end

  # A fraction, then a whole number, then a fraction again, in a field made with whole numbers.
  def test_a_field_of_whole_numbers_given_a_fraction_then_a_whole_number
    agrees("floater.sink = 2.5, then 7", reads: DRAWN_SINK_ANSWERS, passes: 6, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 2)
      halves = wholes = rounded = exact = 0
      n = 0
      game_loop do
        n += 1
        floaters << DrawnFloater.new(1, 2.0, 4) if floaters.empty?
        floaters.each do |floater|
          floater.sink = 2.5 if n == 2
          floater.sink = 7 if n == 4
          halves += 1 if floater.sink == 2.5
          wholes += 1 if floater.sink == 7
          rounded += 1 if floater.sink / 4 == 1
          exact += 1 if floater.sink / 4 == 0.625
        end
      end
    end
  end

  # Things setup put in the Array, one with a whole number and one with a fraction in the field,
  # then given the other kind: setup fills the pool, so the byte beside the field is filled too.
  def test_a_field_of_fractions_given_a_whole_number_by_the_things_setup_put_in
    agrees("setup puts a floater with sink 3 and one with 1.5", reads: DRAWN_SINK_ANSWERS, passes: 4, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 3)
      floaters << DrawnFloater.new(1, 2.0, 3)
      floaters << DrawnFloater.new(9, 2.0, 1.5)
      halves = wholes = rounded = exact = 0
      game_loop do
        floaters.each do |floater|
          halves += 1 if floater.sink == 1.5
          wholes += 1 if floater.sink == 3
          rounded += 1 if floater.sink / 4 == 0
          exact += 1 if floater.sink / 4 == 0.375
        end
      end
    end
  end

  # Things added as the game plays, each with a whole number or a fraction as given: the pool's
  # spawn writes the byte.
  def test_a_field_of_fractions_given_a_whole_number_by_the_things_added_as_the_game_plays
    agrees("floaters << sink 3 on odd passes, 1.5 on even", reads: DRAWN_SINK_ANSWERS, passes: 6, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 6)
      halves = wholes = rounded = exact = 0
      n = 0
      game_loop do
        n += 1
        floaters << DrawnFloater.new(n, 2.0, n.odd? ? 3 : 1.5) if floaters.size < 4
        floaters.each do |floater|
          halves += 1 if floater.sink == 1.5
          wholes += 1 if floater.sink == 3
          rounded += 1 if floater.sink / 4 == 0
          exact += 1 if floater.sink / 4 == 0.375
        end
      end
    end
  end

  # A field of the Struct named as the pool's byte beside the field that holds a whole number and a
  # fraction.
  def test_a_field_named_like_the_byte_beside_a_field_that_holds_a_whole_number_and_a_fraction
    agrees("sink_kind is a field of its own", reads: %i[halves wholes kinds], passes: 6, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      floaters = Array.new(capacity: 2)
      halves = wholes = kinds = 0
      n = 0
      game_loop do
        n += 1
        floaters << DrawnClashFloater.new(1, 2.0, 3, 7) if floaters.empty?
        floaters.each do |floater|
          floater.sink = n.odd? ? 3 : 0.5
          halves += 1 if floater.sink == 0.5
          wholes += 1 if floater.sink == 3
          kinds += 1 if floater.sink_kind == 7
        end
      end
    end
  end

  # Ruby's walk asks the size each round, so it reaches a thing added during it; so does the cartridge's.
  def test_a_walk_reaches_a_thing_added_during_it
    agrees("drops << DrawnDrop.new in drops.each, while size < 4", reads: %i[m], passes: 5, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 6)
      m = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each do |drop|
          m += drop.x
          drops << DrawnDrop.new(drop.x + 1, 2, 1) if drops.size < 4
        end
      end
    end
  end

  # The one added by the last thing of the walk is reached too, and a thing removed in the walk leaves the way on.
  def test_a_walk_reaches_the_thing_the_last_one_added_and_its_index
    agrees("each_with_index, the last thing adds one", reads: %i[m n], passes: 6, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 3)
      m = 0
      n = 0
      game_loop do
        n += 1
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each_with_index do |drop, at|
          m += drop.x * 10 + at
          drop.y += 1
          drops << DrawnDrop.new(drop.x + 1, 2, 1) if drop.x < 3 && drops.size < 3 && drop.y > 3
        end
      end
    end
  end

  # The body calls a routine that walks the same Array before it adds: each walk keeps its own
  # place.
  def test_a_walk_that_adds_and_calls_a_routine_walking_the_same_array
    agrees("call :sum_up in drops.each that adds", reads: %i[m total], passes: 4, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 8)
      m = 0
      total = 0
      func(:sum_up) do
        total = 0
        drops.each { |each| total += each.x * each.y }
      end
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        m = 0
        drops.each do |drop|
          drops << DrawnDrop.new(drop.x + 1, 3, 1) if drops.size < 6 && drop.y > 2
          call :sum_up
          m = (m * 7) + total + drop.x
          drop.y += 1
          drops << DrawnDrop.new(drop.x + 2, 2, 1) if drops.size < 4
        end
      end
    end
  end

  # A thing removed in the turn that adds one: the first, one in the middle, and the last, which
  # then is both gone and the one whose link leads on. An Array's own walk refuses a removal, so
  # this is asked of the pool under it, whose walk is the same (Pool#each, `reach_pushed:`); Ruby's
  # `each` over things only marked as gone gives the same order.
  def test_a_walk_reaches_the_thing_added_in_the_turn_that_removes_one
    { 1 => [1234, 234], 2 => [1234, 134], 3 => [1234, 124] }.each do |gone, orders|
      program = built_program(:compiled) do
        TestDrawnArrays.drawn_screen(self)
        things = pool :thing, id: 0, capacity: 6
        3.times { |at| things.spawn(id: at + 1) }
        passes = 0
        first = 0
        order = 0
        game_loop do
          order = 0
          things.each(reach_pushed: true) do |thing|
            order = (order * 10) + thing.id
            if passes == 0 && thing.id == gone
              thing.remove
              things.spawn(id: 4)
            end
          end
          first = order if passes == 0
          passes += 1
        end
      end
      run = game_player.run(program, frames: 4)

      assert_equal orders, [run[:first], run[:order]], "thing #{gone} removed"
    end
  end

  # The same three, with the thing removed by a walk inside the turn: nothing in the turn hands the
  # outer walk's thing to a verb, so a lowering that keeps that thing only in a register or as a
  # place of its own, and not as a variable (SNES::Lowering#scaled_current), does so here.
  def test_a_walk_reaches_the_thing_added_in_a_turn_where_another_walk_removes_one
    { 1 => [1234, 234], 2 => [1234, 134], 3 => [1234, 124] }.each do |gone, orders|
      program = built_program(:compiled) do
        TestDrawnArrays.drawn_screen(self)
        things = pool :thing, id: 0, capacity: 6
        3.times { |at| things.spawn(id: at + 1) }
        passes = 0
        first = 0
        order = 0
        game_loop do
          order = 0
          things.each(reach_pushed: true) do |thing|
            order = (order * 10) + thing.id
            if passes == 0 && thing.id == gone
              things.each { |other| other.remove if other.id == gone }
              things.spawn(id: 4)
            end
          end
          first = order if passes == 0
          passes += 1
        end
      end
      run = game_player.run(program, frames: 4)

      assert_equal orders, [run[:first], run[:order]], "thing #{gone} removed"
    end
  end

  # The thing is compared with another after the add, when nothing the walk loaded before the body
  # is left.
  def test_a_walk_that_adds_tells_its_thing_from_another_after_the_add
    program = built_program(:compiled) do
      TestDrawnArrays.drawn_screen(self)
      things = pool :thing, id: 0, met: 0, capacity: 6
      2.times { |at| things.spawn(id: at + 1) }
      order = 0
      met = 0
      game_loop do
        things.each do |mover|
          order = 0
          things.each(reach_pushed: true) do |other|
            things.spawn(id: other.id + 2) if things.count < 5
            other.met += 1 if other.index != mover.index
            order = (order * 10) + other.id
          end
        end
        met = 0
        things.each { |thing| met = (met * 10) + thing.met }
      end
    end
    run = game_player.run(program, frames: 2)

    assert_equal [12_345, 55_666], [run[:order], run[:met]]
  end

  # Ruby grows an Array that a walk adds to; the console's has the room it was given, and stops naming it.
  def test_an_add_meeting_a_full_array_in_a_walk_stops_the_game
    stops("drops << in drops.each past capacity", /drops.*(room|full)|(room|full).*drops/i, passes: 3, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 3)
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each { |drop| drops << DrawnDrop.new(drop.x + 1, 2, 1) }
      end
    end
  end

  def test_hunt_last_adds_twice
    agrees("several adds in one step on last", reads: %i[m], passes: 2, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 8)
      m = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each do |drop|
          m = m * 10 + drop.x
          if drops.size < 4
            drops << DrawnDrop.new(drop.x + 1, 2, 1)
            drops << DrawnDrop.new(drop.x + 2, 2, 1)
          end
        end
      end
    end
  end

  def test_hunt_index
    agrees("index", reads: %i[m], passes: 2, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 8)
      m = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each_with_index do |drop, i|
          m = m * 10 + i
          drops << DrawnDrop.new(drop.x + 1, 2, 1) if drops.size < 4
        end
      end
    end
  end

  def test_hunt_nested_same
    agrees("nested same, inner adds", reads: %i[m], passes: 2, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 8)
      m = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each do |a|
          m += a.x * 100
          drops.each do |b|
            m += b.x
            drops << DrawnDrop.new(b.x + 1, 2, 1) if drops.size < 3
          end
        end
      end
    end
  end

  def test_hunt_nested_other
    agrees("other array inside, adds to outer", reads: %i[m], passes: 2, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 8)
      sparks = Array.new(capacity: 4)
      m = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        sparks << DrawnSpark.new(1, 1, 1) if sparks.empty?
        drops.each do |a|
          m = m * 10 + a.x
          sparks.each do |s|
            drops << DrawnDrop.new(a.x + 1, 2, 1) if drops.size < 3
          end
        end
      end
    end
  end

  def test_hunt_freed_slot_order
    agrees("freed slot order", reads: %i[m], passes: 2, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 4)
      m = 0
      game_loop do
        if drops.empty?
          drops << DrawnDrop.new(1, 2, 1)
          drops << DrawnDrop.new(2, 2, 1)
          drops << DrawnDrop.new(3, 2, 1)
          drops.shift
        end
        drops.each do |d|
          m = m * 10 + d.x
          drops << DrawnDrop.new(d.x + 5, 2, 1) if d.x == 2 && drops.size < 3
        end
      end
    end
  end

  def test_hunt_add_in_reverse_inside_each
    agrees("reverse_each adds inside each", reads: %i[m], passes: 2, on: COMPILER) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 8)
      m = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.each do |a|
          m = m * 10 + a.x
          drops.reverse_each { |b| drops << DrawnDrop.new(b.x + 1, 2, 1) if drops.size < 3 }
        end
      end
    end
  end

  # Taking from an Array with nothing in it shows what the same game shows where it asks first.
  def test_shift_on_an_empty_array_draws_as_where_the_game_asks_first
    asked = scene_screens { play = scene(DrawnShiftAskedScene); game_loop { play.update } }
    taken = scene_screens { play = scene(DrawnShiftScene); game_loop { play.update } }

    assert_operator taken.uniq.size, :>, 1, "the picture never changes"
    assert_equal asked, taken
  end

  def test_what_else_is_refused_naming_it
    REFUSED.each do |name, (words, game)|
      refused(name, words, on: :compiled) do
        post = TestDrawnArrays.drawn_screen(self)
        instance_exec(post, &game)
      end
    end
  end

  def test_what_is_not_built_is_refused_naming_it
    refused("put_in_layer given a setting it has not", /`put_in_layer` on the Array `drops` of things drawn as sprites, given other than/, on: :compiled) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 2)
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        drops.put_in_layer :walkers, now: true
      end
    end
    refused("no capacity", /with no `capacity:`/, on: :compiled) do
      TestDrawnArrays.drawn_screen(self)
      drops = []
      game_loop { drops << DrawnDrop.new(1, 2, 1) }
    end
    refused("an item at a place", /`\[\]` on the Array `drops` of things drawn as sprites/, on: :compiled) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 2)
      a = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1) if drops.empty?
        a = drops[0].x
      end
    end
    refused("the answer of shift", /The answer of `shift` on the Array `drops`/, on: :compiled) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 2)
      a = 0
      game_loop do
        drops << DrawnDrop.new(1, 2, 1)
        a = drops.shift.x
      end
    end
    refused("an object kept, then added", /where it is not a new DrawnDrop made on this line/, on: :compiled) do
      TestDrawnArrays.drawn_screen(self)
      drops = Array.new(capacity: 2)
      game_loop do
        drop = DrawnDrop.new(1, 2, 1)
        drops << drop
      end
    end
  end

  # A tiled screen with the pictures these games draw, and a sprite that never moves, so there is something to show
  # before the first thing is added: the sprite, which it gives.
  def self.drawn_screen(game)
    game.instance_eval do
      screen :tiled
      layers :walkers
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      image(:spark_a, "#" => :yellow) { Minitest::Test::SOLID_TILE }
      image(:spark_b, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:post, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:walker, "#" => :blue, "." => :transparent) { "##......\n" * 8 }
      image(:walker_up, "#" => :cyan) { Minitest::Test::SOLID_TILE }
      layer(:walkers) { sprite(:post, at: [60, 130]) }
    end
  end

  private

  # A red square and a green one over it, eight pixels right and down, put in order as +order+
  # (handed the game and the Array) asks: the colour where they overlap, on each frame.
  def two_squares_shown(order, frames: 6)
    program = built_program(:compiled) do
      screen :tiled
      image(:red_square, "#" => :red) { (["#" * 16] * 16).join("\n") }
      image(:green_square, "#" => :green) { (["#" * 16] * 16).join("\n") }
      squares = Array.new(capacity: 4)
      order&.call(self, squares)
      placed = false
      game_loop do
        unless placed
          placed = true
          squares << DrawnSquare.new(40, 40, 1)
          squares << DrawnSquare.new(48, 48, 2)
          squares.each { |square| square.face :green if square.near == 2 }
        end
      end
    end
    shown = []
    player = game_player
    player.each_vblank { shown << player.screen.pixel(52, 52) }
    player.run(program, frames: frames)
    shown
  end

  # What +game+, built on the compiler, shows on each of +frames+ frames.
  def compiled_screens(frames, &game)
    program = built_program(:compiled) do
      TestDrawnArrays.drawn_screen(self)
      instance_exec(&game)
    end
    screens = []
    player = game_player
    player.each_vblank { screens << player.screen.shown.hash }
    player.run(program, frames: frames)
    screens
  end

  # +game+ built on the compiler, whose things ask `overlaps?` and `off_screen?`, shows +pictures+ on
  # one that read `Bounds` as Ruby, when it still played these games (the commit before
  # one that read VBlank's own `Bounds` as Ruby, when it still played these games (the commit before
  # `Bounds` was walked).
  private def things_ask_their_boxes(frames, pictures, &game)
    program = built_program(:compiled) do
      post = TestDrawnArrays.drawn_screen(self)
      instance_exec(post, &game)
    end
    screens = []
    player = game_player
    player.each_vblank { screens << picture_checksum(player.screen) }
    player.run(program, frames: frames)
    assert_pictures_as_on_the_advance pictures, screens
  end

# +game+ built on the compiler shows, on each of +frames+ frames, the picture the old front end showed
# (OLD_FRONT_END_PICTURES, by the test's name).
  def same_as_old_front_end(frames, &game)
    program = built_program(:compiled) do
      post = TestDrawnArrays.drawn_screen(self)
      instance_exec(post, &game)
    end
    screens = []
    player = game_player
    player.each_vblank { screens << picture_checksum(player.screen) }
    player.run(program, frames: frames)
    # The things move, so a picture that stays the same on every frame shows none of them.
    assert_operator screens.uniq.size, :>, 1, "the picture never changes"
    assert_pictures_as_on_the_advance OLD_FRONT_END_PICTURES.fetch(name.to_sym), screens,
                                      "the compiler's picture differs from the old front end's"
  end

# The part of a picture every console shows, its top left 160 by 144 (the Color's screen), as a
# number.
  def picture_checksum(screen)
    Zlib.crc32((0...144).map { |y| (0...160).map { |x| screen.pixel(x, y) }.join(",") }.join(";"))
  end

# +seen+, a checksum of each frame this console showed, is +expected+, the Advance's. A console that
# places its sprites before the wait (no framework_drawing_lag) shows each pass a frame sooner, so
# the Advance's second frame is not one of its own.
  def assert_pictures_as_on_the_advance(expected, seen, message = nil)
    sooner = 1 - framework_drawing_lag
    as_here = [expected.first, *expected.drop(1 + sooner)]
    assert_equal as_here, seen.first(as_here.size), message
  end

  # The picture on each of 8 frames of +game+ built on the compiler, on a tiled screen with a post and a drop to draw.
  private def scene_screens(&game)
    program = built_program(:compiled) do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      image(:post, "#" => :green) { Minitest::Test::SOLID_TILE }
      instance_exec(&game)
    end
    screens = []
    player = game_player
    player.each_vblank { screens << player.screen.shown.hash }
    player.run(program, frames: 8)
    screens
  end
end
