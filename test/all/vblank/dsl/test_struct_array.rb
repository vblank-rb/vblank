# frozen_string_literal: true

require "test_helper"

require_relative "../../../struct_array_parts"
require "struct_array_plain_parts"
require "first_pass_presses"
require "object_array_reading"

# An Array of Structs that game code changes is a pool (DSL::StructArray), and plays as the same
# game written with `pool`. Each test plays a tiny game and reads what it leaves, on every lowering.
class TestStructArray < Minitest::Test
  include FirstPassPresses
  include ObjectArrayReading

  # The Structs and parts of test/struct_array_parts.rb and test/struct_array_plain_parts.rb, which
  # are in a folder above the games'.
  STRUCT_PARTS = %w[Spark Drop Coin Stone FlockPart HatcheryPart KeptTally HandedPush Arrow BackTile FrontTile
                    LayeredGuard Flag PlainDrop PlainMover PlainSpeeds PlainBlockMover].freeze

  private def game_of(&) = VBlank.game("STRUCTS", consoles: [game_console], allow: STRUCT_PARTS, &)

  # The tree the game plays as on this run's console, as a game file's is built for it.
  private def program_of(game) = game.program(console: game_console, for_computer: computer_run?, variant: VBlank::Testing.variant)

  private def played(frames:, &)
    player = game_player
    player.run(program_of(game_of(&)), frames: frames)
    player
  end

  # The live things of a pool of sparks, each as [x, y, vy], in no order a slot would give.
  private def live_pooled_sparks(player)
    xs, ys, vys = %i[x y vy].map { |field| player.pool(:sparks, field) }
    xs.zip(ys, vys).reject { |x, _, _| x.nil? }.sort
  end

  # The live sparks' fields, each as [x, y, vy], in no order a slot would give.
  private def live_sparks(player) = things_in(player, :sparks, Spark).sort

  # A spark a pass, at 10 pixels a pass across, falling 1.5 a pass; the oldest goes when four
  # are up, and one past 5 goes too.
  def test_an_array_of_structs_plays_as_the_same_game_written_with_pool
    structs = played(frames: 6) do
      sparks = Array.new(capacity: 4)
      frame = 0
      game_loop do
        frame += 1
        sparks.shift if sparks.size == 4
        sparks << Spark.new(frame * 10, 0.0, 1.5)
        sparks.each { |s| s.y += s.vy }
        sparks.delete_if { |s| s.y > 5 }
      end
    end
    pooled = played(frames: 6) do
      sparks = pool :sparks, x: 0, y: 0.0, vy: 0.0, capacity: 4, on_full: :recycle_oldest
      frame = 0
      game_loop do
        frame += 1
        sparks.spawn x: frame * 10, y: 0.0, vy: 1.5
        sparks.each { |s| s.y += s.vy }
        sparks.each { |s| s.remove if s.y > 5 }
      end
    end

    assert_equal live_pooled_sparks(pooled), live_sparks(structs)
    assert_equal [[40, 4.5, 1.5], [50, 3.0, 1.5], [60, 1.5, 1.5]], live_sparks(structs)
  end

  # Drops fall by their own method, two pixels a pass, drawn as 8x8 green squares. Two are
  # added on the first pass, so the picture shows them at y 6 after three passes
  # (a pass behind on the Advance, `framework_drawing_lag`).
  def test_a_struct_drawn_as_a_picture_shows_each_thing_and_runs_its_own_methods
    player = played(frames: 3 + framework_drawing_lag) do
      screen :tiled
      image(:drop, "#" => :green) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      started = 0
      game_loop do
        if started == 0
          drops << Drop.new(20, 0)
          drops << Drop.new(60, 0)
          started = 1
        end
        drops.each(&:fall)
      end
    end

    assert_equal [2 * (3 + framework_drawing_lag)] * 2, player.pool(:drops, :y).compact
    green = Color.resolve(:green)
    assert_equal green, player.screen.pixel(20, 6)
    assert_equal green, player.screen.pixel(67, 13)
    refute_equal green, player.screen.pixel(40, 6)
  end

  # The other verbs, each into a variable of its own: how many, how many past 25, whether any,
  # the position in the walk of the one at x 30, and the oldest left after one shift.
  def test_an_array_of_structs_counts_walks_and_empties_as_ruby_does
    player = played(frames: 1) do
      coins = Array.new(capacity: 8)
      many = 0
      past = 0
      some = 0
      none = 0
      at = -1
      oldest = 0
      newest = 0
      game_loop do
        [10, 20, 30, 40].each { |x| coins << Coin.new(x: x, worth: 1) }
        coins.shift
        many = coins.size
        past = coins.count { |coin| coin.x > 25 }
        some = 1 if coins.any?
        coins.each_with_index { |coin, position| at = position if coin.x == 30 }
        coins.each { |coin| oldest = coin.x if oldest == 0 }
        coins.reverse_each { |coin| newest = coin.x if newest == 0 }
        coins.clear
        none = 1 if coins.empty?
      end
    end

    assert_equal [3, 2, 1, 1, 20, 40, 1],
                 %i[many past some at oldest newest none].map { |name| player[name] }
  end

  # A part's Array in an instance variable, filled by another of its methods. Each bird falls by its
  # own speed: 1, 2 and 3 a pass. Only the birds' y changes, so each bird's y is a number of the
  # game's.
  def test_a_parts_array_of_structs_in_an_instance_variable_plays_as_ruby_does
    player = played(frames: 3) do
      FlockPart.new(self)
      game_loop { call :flock_tick }
    end

    ys = (0..2).map { |bird| player[:"FlockPart_1_birds_#{bird}_y"] }

    assert_equal [3, 6, 9], ys
  end

  # A part kept in a game block with `||=` is made on the first pass and is the same part after, as
  # in Ruby: the things its initialize puts in go in on the first pass alone, not again on every
  # pass the block plays.
  def test_a_part_kept_in_the_game_loop_fills_its_array_once
    player = played(frames: 10) do
      game_loop do
        @flock ||= FlockPart.new(self)
        call :flock_tick
      end
    end

    ys = (0..2).map { |bird| player[:"flock_birds_#{bird}_y"] }

    assert_equal [10, 20, 30], ys
  end

  # Made with no `||=`, Ruby makes a new part and a new Array on every pass, so it is refused.
  def test_a_part_filling_its_array_made_on_every_pass_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      played(frames: 1) do
        game_loop do
          FlockPart.new(self)
          call :flock_tick
        end
      end
    end

    assert_match(/An object made as the game plays that holds an Array made in per-frame code/, error.message)
  end

  # A part made while no game is being built (above `VBlank.game`) is plain Ruby's:
  # `Array.new(capacity:)` makes an ordinary Array there, which keeps what the part puts in, as
  # Ruby's does. A thread of its own has no build open, whatever an earlier test on this one left.
  def test_a_parts_array_of_structs_made_with_no_game_being_built_is_rubys_own
    eggs = Thread.new { HatcheryPart.new(nil).lay }.value

    assert_equal [0, 1, 9], eggs.map(&:x)
  end

  # A finished build leaves no game open: a part made after it is not put into that game, and its
  # Array is an ordinary one.
  def test_a_part_made_after_a_build_is_rubys_own
    eggs = Thread.new do
      VBlank.build("AFTER", console: :gba, err: nil) { game_loop {} }
      HatcheryPart.new(nil).lay
    end.value

    assert_equal [0, 1, 9], eggs.map(&:x)
  end

  # Only an Array the part makes in its initialize is filled once. A push there into an Array
  # handed in runs every time the line making the object runs, as Ruby's does.
  def test_an_object_made_in_the_game_loop_pushes_into_handed_arrays_every_pass
    player = played(frames: 4) do
      notes = Array.new(capacity: 8)
      sparks = Array.new(capacity: 8)
      game_loop do
        HandedPush.new(notes, sparks, 7)
        # Never true: these lines tell the build both are Arrays the game changes.
        if notes.size > 8
          notes << 1
          sparks << Spark.new(1, 0, 0)
        end
      end
    end

    assert_equal [7, 7, 7, 7], player.list(:notes)
    assert_equal [7, 7, 7, 7], things_in(player, :sparks, Spark, :x).flatten
  end

  # A save that keeps a part's Array keeps the things in it, so a game loaded on a fresh power-on
  # has the eggs it saved: the two it started with and the one laid.
  def test_a_part_filled_once_and_saved_is_not_filled_again_after_a_load
    program = game_of do
      part :hold
      hatchery = HatcheryPart.new(self)
      files = save_data(:file) { keep part: :hold }
      files[0].load
      game_loop do
        if pressed(:a)
          hatchery.lay
          files[0].save
        end
      end
    end.then { |game| program_of(game) }
    store = SaveImage.new
    game_player(save: store).input_each_frame(&presses_from_first_pass({ 2 => :a })).run(program, frames: 8)
    loaded = game_player(save: store).run(program, frames: 2)

    assert_equal [0, 1, 9], things_in(loaded, :hatchery_eggs, Spark, :x).flatten.sort
  end

  # The same part made with `||=` in a scene belongs to the scene and the part its line is in, so
  # the save keeps its Array, and the line does not fill it again after a load.
  def test_a_part_filled_by_or_assign_in_a_scene_and_saved_is_not_filled_again_after_a_load
    program = game_of do
      part :hold
      files = save_data(:file) { keep part: :hold }
      files[0].load
      scene :play do
        hatchery = (@hatchery ||= HatcheryPart.new(self))
        if pressed(:a)
          hatchery.lay
          files[0].save
        end
      end
      mode = :play
      game_loop do
        mode = :play
        call mode
      end
    end.then { |game| program_of(game) }
    store = SaveImage.new
    game_player(save: store).input_each_frame(&presses_from_first_pass({ 2 => :a })).run(program, frames: 8)
    loaded = game_player(save: store).run(program, frames: 2)

    assert_equal [0, 1, 9], things_in(loaded, :hatchery_eggs, Spark, :x).flatten.sort
  end

  # A part kept in a local of the game block, its number changed and saved: a fresh power-on loads
  # it, and the part's `initialize` does not set it back to its start.
  def test_a_part_kept_in_a_scene_and_saved_keeps_its_number_after_a_load
    program = game_of do
      part :hold
      tally = KeptTally.new
      files = save_data(:file) { keep part: :hold }
      files[0].load
      shown = 0
      scene :play do
        if pressed(:a)
          tally.bump
          files[0].save
        end
        shown = tally.count
      end
      mode = :play
      game_loop do
        mode = :play
        call mode
      end
    end.then { |game| program_of(game) }
    store = SaveImage.new
    game_player(save: store).input_each_frame(&presses_from_first_pass({ 2 => :a, 4 => :a })).run(program, frames: 8)
    loaded = game_player(save: store).run(program, frames: 2)

    assert_equal 7, loaded[:shown]
  end

  # The same part made with `||=` in the scene keeps its number too: loaded above the loop, the line
  # does not set it back to its start on the first pass.
  def test_a_part_made_with_or_assign_in_a_scene_and_saved_keeps_its_number_after_a_load
    program = game_of do
      part :hold
      files = save_data(:file) { keep part: :hold }
      files[0].load
      shown = 0
      scene :play do
        tally = (@tally ||= KeptTally.new)
        if pressed(:a)
          tally.bump
          files[0].save
        end
        shown = tally.count
      end
      mode = :play
      game_loop do
        mode = :play
        call mode
      end
    end.then { |game| program_of(game) }
    store = SaveImage.new
    game_player(save: store).input_each_frame(&presses_from_first_pass({ 2 => :a, 4 => :a })).run(program, frames: 8)
    loaded = game_player(save: store).run(program, frames: 2)

    assert_equal 7, loaded[:shown]
  end

  # Only the part's own making is once: a push in another of its methods, called on every pass,
  # puts a thing in on every pass.
  def test_a_part_kept_in_the_game_loop_pushes_from_its_other_methods_every_pass
    player = played(frames: 3) do
      game_loop { (@hatchery ||= HatcheryPart.new(self)).lay }
    end

    assert_equal [0, 1, 9, 9, 9], things_in(player, :hatchery_eggs, Spark, :x).flatten.sort
  end

  # The Struct's file is not read as game code, so its `self.y += 2` is Ruby's own setter, which
  # the walk's object answers by changing the field.
  def test_a_structs_method_from_a_plain_file_changes_its_field
    player = played(frames: 3) do
      drops = Array.new(capacity: 2)
      started = 0
      game_loop do
        if started == 0
          drops << PlainDrop.new(5, 0)
          started = 1
        end
        drops.each(&:fall)
      end
    end

    assert_equal [6], things_in(player, :drops, PlainDrop, :y).flatten
  end

  # Three things, the first and the third alike. Walked against each other, `==` and `eql?` hold for
  # two things whose fields are all equal, as a Struct's do, and `equal?` for a thing and itself.
  def test_things_compare_as_rubys_structs_do
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      same = 0
      alike = 0
      itself = 0
      game_loop do
        sparks << Spark.new(1, 2, 3)
        sparks << Spark.new(4, 5, 6)
        sparks << Spark.new(1, 2, 3)
        sparks.each { |a| sparks.each { |b| same += 1 if a == b } }
        sparks.each { |a| sparks.each { |b| alike += 1 if a.eql?(b) } }
        sparks.each { |a| sparks.each { |b| itself += 1 if a.equal?(b) } }
      end
    end

    assert_equal [5, 5, 3], %i[same alike itself].map { |name| player[name] }
  end

  # A thing kept past its walk is still that thing: `pick` is the spark at x 10, read after the
  # walk, and a change to it after the walk changes that spark.
  def test_a_thing_kept_past_its_walk_is_still_that_thing
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      picked = 0
      game_loop do
        sparks << Spark.new(10, 0, 0)
        sparks << Spark.new(20, 0, 0)
        pick = nil
        sparks.each { |s| pick = s if s.x == 10 }
        picked = pick.x
        pick.y = 7
      end
    end

    assert_equal 10, player[:picked]
    assert_equal [[10, 7, 0], [20, 0, 0]], live_sparks(player)
  end

  # The Struct's file is not read as game code, and its methods run as game code all the same:
  # Ruby's `?:` on a test the game makes picks a side as the game plays. From x 4: 5, 6, then 9.
  def test_a_structs_method_from_a_plain_file_asks_its_tests_as_the_game_plays
    player = played(frames: 3) do
      movers = Array.new(capacity: 2)
      started = 0
      game_loop do
        if started == 0
          movers << PlainMover.new(4)
          started = 1
        end
        movers.each(&:step)
      end
    end

    assert_equal [9], things_in(player, :movers, PlainMover, :x).flatten
  end

  # A method made with `define_method` is a block, not a `def`, and the compiler builds the Struct
  # as it is: the mover is put in, and the game plays on.
  def test_a_structs_method_made_with_define_method_builds_as_rubys_own
    player = played(frames: 1) do
      movers = Array.new(capacity: 2)
      game_loop { movers << PlainBlockMover.new(4) }
    end

    assert_equal [[4]], things_in(player, :movers, PlainBlockMover)
  end

  # Filled only while building, the Array stays Ruby's, and its `capacity:` is only room.
  def test_an_array_filled_only_while_building_stays_rubys
    player = played(frames: 1) do
      walls = Array.new(capacity: 4)
      walls << Spark.new(1, 2, 3)
      walls << Spark.new(4, 5, 6)
      total = 0
      game_loop { walls.each { |wall| total += wall.x } }
    end

    assert_equal 5, player[:total]
  end

  # A thing kept in a local first, or walked from another Array, makes an Array of Structs too.
  def test_a_thing_put_in_from_a_local_or_another_array_makes_an_array_of_structs
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      fallen = Array.new(capacity: 4)
      game_loop do
        spark = Spark.new(10, 0, 0)
        sparks << spark
        sparks << Spark.new(20, 9, 0)
        sparks.each { |s| fallen << s if s.y > 5 }
      end
    end

    assert_equal [[10, 0, 0], [20, 9, 0]], live_sparks(player)
    assert_equal [20], things_in(player, :fallen, Spark, :x).flatten
  end

  # A thing made and changed in one line with `tap` before it goes in is still a thing.
  def test_a_thing_changed_with_tap_as_it_goes_in_makes_an_array_of_structs
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop do
        sparks.clear
        sparks << Spark.new(1, 0, 0).tap { |s| s.x = 9 }
      end
    end

    assert_equal [[9, 0, 0]], live_sparks(player)
  end

  # A fraction given to a field in a walk makes that field hold fractions, as a fraction put into
  # an Array of numbers does.
  def test_a_fraction_given_to_a_field_in_a_walk_makes_it_hold_fractions
    player = played(frames: 2) do
      sparks = Array.new(capacity: 4)
      started = 0
      game_loop do
        if started == 0
          sparks << Spark.new(10, 0, 0)
          started = 1
        end
        sparks.each do |s|
          s.vy = 0.5
          s.y += 0.5
        end
      end
    end

    assert_equal [[10, 1.0, 0.5]], live_sparks(player)
  end

  # A fraction from a method's answer goes into a field the build saw only whole numbers for: the
  # field holds fractions from the next build, so the game plays as Ruby does.
  def test_a_fraction_the_build_cannot_see_makes_the_field_hold_fractions
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop { sparks << Spark.new(1, 2, PlainSpeeds.half(self)) }
    end

    assert_equal [[1, 2, 0.5]], live_sparks(player)
  end

  # Two `shift`s during a walk take out the two oldest, as two outside one do.
  def test_two_shifts_in_a_walk_take_out_two_things
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      left = 0
      game_loop do
        [1, 2, 3, 4].each { |x| sparks << Spark.new(x, 0, 0) }
        sparks.each do |s|
          if s.x == 1
            sparks.shift
            sparks.shift
          end
        end
        left = sparks.size
      end
    end

    assert_equal 2, player[:left]
    assert_equal [3, 4], live_sparks(player).map(&:first)
  end

  # An arrow whose picture faces right, turned left: the picture is mirrored, so its painted left
  # half shows on the right.
  def test_a_thing_drawn_facing_right_faces_left_as_its_picture_mirrored
    player = played(frames: 2) do
      screen :tiled
      image(:arrow, "#" => :green, "." => :transparent) { "####....\n" * 8 }
      arrows = Array.new(capacity: 2)
      started = 0
      game_loop do
        if started == 0
          arrows << Arrow.new(20, 0)
          started = 1
        end
        arrows.each { |arrow| arrow.face :left }
      end
    end

    green = Color.resolve(:green)
    assert_equal green, player.screen.pixel(27, 4)
    refute_equal green, player.screen.pixel(20, 4)
  end

  # Two tiles at one place, each in its Struct's layer: the one in the front layer shows, though
  # its Array is made last.
  def test_a_thing_drawn_in_a_layer_stands_at_that_layers_depth
    player = played(frames: 2) do
      screen :tiled
      layers :back, :front
      image(:green_tile, "#" => :green) { "########\n" * 8 }
      image(:red_tile, "#" => :red) { "########\n" * 8 }
      fronts = Array.new(capacity: 1)
      backs = Array.new(capacity: 1)
      started = 0
      game_loop do
        if started == 0
          backs << BackTile.new(20, 0)
          fronts << FrontTile.new(20, 0)
          started = 1
        end
      end
    end

    assert_equal Color.resolve(:red), player.screen.pixel(23, 4)
  end

  # A routine runs wherever it is called, so its `shift`, called twice in a walk, takes out two too.
  def test_two_shifts_by_a_routine_called_in_a_walk_take_out_two_things
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      func(:drop_oldest) { sparks.shift }
      game_loop do
        [1, 2, 3, 4].each { |x| sparks << Spark.new(x, 0, 0) }
        sparks.each do |s|
          if s.x == 1
            call :drop_oldest
            call :drop_oldest
          end
        end
      end
    end

    assert_equal [3, 4], live_sparks(player).map(&:first)
  end

  # Ruby would grow the Array, and a console cannot, so the push stops the game, as a push onto
  # a full Array of numbers does, in the same words.
  def test_a_push_onto_a_full_array_of_structs_stops_the_game_naming_it
    error = assert_raises(VBlank::IR::ProgramError) do
      played(frames: 2) do
        sparks = Array.new(capacity: 4)
        game_loop { 6.times { |n| sparks << Spark.new(n, 0, 0) } }
      end
    end

    assert_match(/`sparks` is full: it has room for 4/, error.message)
    refute_match(/\b(list|pool)\b/, error.message)
  end

  # The push that fits does what Ruby's does, and the game goes on.
  def test_a_push_tested_against_the_size_keeps_the_first_four
    player = played(frames: 2) do
      sparks = Array.new(capacity: 4)
      game_loop { 6.times { |n| sparks << Spark.new(n, 0, 0) if sparks.size < 4 } }
    end

    assert_equal [0, 1, 2, 3], live_sparks(player).map(&:first)
  end

  # A thing taken out and another put in during a walk of the same Array play as Ruby's walk does:
  # it goes by place, and asks the size each round: the walk ends after the one it began with.
  def test_a_shift_then_a_push_in_a_walk_of_the_same_array_plays_as_ruby_does
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      sparks << Spark.new(0, 0, 0)
      game_loop do
        sparks.each do |s|
          if s.x == 0
            sparks.shift
            sparks << Spark.new(9, 0, 0)
          end
        end
      end
    end

    assert_equal [[9, 0, 0]], live_sparks(player)
  end

  # A shift in a routine the walk calls gives the push after it room, as it does in Ruby: the oldest
  # goes, then 9 is put last, and the walk goes on by place over what is left.
  def test_a_push_in_a_walk_with_room_made_by_a_routine_plays_as_ruby_does
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      4.times { |n| sparks << Spark.new(n, 0, 0) } if sparks.empty?
      func(:drop_oldest) { sparks.shift }
      game_loop do
        sparks.each do |s|
          if s.x == 0
            call :drop_oldest
            sparks << Spark.new(9, 0, 0)
          end
        end
      end
    end

    assert_equal [1, 2, 3, 9], things_in(player, :sparks, Spark, :x).flatten
  end

  # A push in a walk of an Array with room joins it at once, as Ruby's does: the newest, seen by
  # every question after it, and by the walk it is in, which goes by place and so reaches it: three
  # visits.
  def test_a_push_in_a_walk_with_room_is_one_of_the_things_at_once
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      visited = 0
      nines = 0
      newest = 0
      2.times { |n| sparks << Spark.new(n, 0, 0) } if sparks.empty?
      game_loop do
        sparks.each do |s|
          visited += 1
          if s.x == 0
            sparks << Spark.new(9, 0, 0)
            nines = sparks.count { |t| t.x == 9 }
            sparks.reverse_each { |t| newest = t.x if newest == 0 }
          end
        end
      end
    end

    assert_equal [0, 1, 9], live_sparks(player).map(&:first)
    assert_equal [3, 1, 9], [player[:visited], player[:nines], player[:newest]]
  end

  # With no `capacity:` Ruby's Array grows as it is pushed to, and the compiler gives the room the
  # game is found to need, so the game plays as Ruby does.
  def test_an_array_of_structs_with_no_capacity_plays_as_ruby_does
    player = played(frames: 1) do
      sparks = Array.new
      game_loop { sparks << Spark.new(1, 2, 3) if sparks.empty? }
    end

    assert_equal [[1, 2, 3]], live_sparks(player)
  end

  # A Data thing cannot change its fields, and the compiler keeps it as Ruby's own object: it is put
  # in.
  def test_an_array_of_data_things_plays_as_ruby_does
    player = played(frames: 1) do
      stones = Array.new(capacity: 4)
      game_loop { stones << Stone.new(x: 1) if stones.empty? }
    end

    assert_equal [[1]], things_in(player, :stones, Stone)
  end

  # A field left out of `Struct.new` is nil in Ruby, and the field keeps that: it holds a flag
  # beside the number that says there is none.
  def test_a_struct_put_in_with_a_field_left_empty_holds_nil_there
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop { sparks << Spark.new(1, 2) if sparks.empty? }
    end

    assert_equal [[1, 2]], things_in(player, :sparks, Spark, :x, :y)
  end

# `rotate!` turns the things as Ruby turns them: the last put in comes first.
  def test_rotate_on_things_turns_them_as_ruby_does
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop do
        sparks << Spark.new(1, 2, 3) if sparks.empty?
        sparks << Spark.new(4, 5, 6) if sparks.size == 1
        sparks.rotate!
      end
    end

    ruby = [Spark.new(1, 2, 3), Spark.new(4, 5, 6)].rotate!.map(&:to_a)
    assert_equal ruby, things_in(player, :sparks, Spark)
  end

# `tally` makes a Hash of counts, which the console has no way to make as the game plays: it is
# refused by name, with the same words for things as for numbers.
  def test_an_array_method_the_compiler_cannot_build_is_refused_by_name
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      played(frames: 1) do
        sparks = Array.new(capacity: 4)
        game_loop do
          sparks << Spark.new(1, 2, 3)
          sparks.tally
        end
      end
    end

    assert_match(/`tally`/, error.message)
  end

  # Four sparks put in out of order, sorted each pass by y: the smallest first, the biggest first
  # by minus the field, and the biggest first with `reverse!`. The walk after the sort reads them
  # in that order. Two have the same y, and keep the order they were put in.
  def test_sort_by_puts_the_things_in_order_of_a_field_as_ruby_does
    player = played(frames: 2) do
      up = Array.new(capacity: 4)
      down = Array.new(capacity: 4)
      turned = Array.new(capacity: 4)
      first_up = 0
      first_down = 0
      first_turned = 0
      second_up = 0
      started = 0
      game_loop do
        if started == 0
          [[1, 30], [2, 10], [3, 40], [4, 10]].each do |x, y|
            up << Spark.new(x, y, 0)
            down << Spark.new(x, y, 0)
            turned << Spark.new(x, y, 0)
          end
          started = 1
        end
        up.sort_by! { |s| s.y }
        down.sort_by! { |s| -s.y }
        turned.sort_by!(&:y).reverse!
        first_up = 0
        second_up = 0
        up.each_with_index do |s, at|
          first_up = s.x if at == 0
          second_up = s.x if at == 1
        end
        first_down = 0
        down.each { |s| first_down = s.x if first_down == 0 }
        first_turned = 0
        turned.each { |s| first_turned = s.x if first_turned == 0 }
      end
    end

    assert_equal [2, 4, 3, 3], %i[first_up second_up first_down first_turned].map { |name| player[name] }
  end

  def test_sort_by_on_an_empty_array_leaves_it_empty
    player = played(frames: 2) do
      sparks = Array.new(capacity: 4)
      many = -1
      game_loop do
        sparks << Spark.new(1, 2, 3) if many > 5 # never: the Array stays empty
        sparks.sort_by! { |s| s.y }
        many = sparks.size
      end
    end

    assert_equal 0, player[:many]
  end

  # A sort in a walk of the same Array plays as Ruby's: one thing is in it, so it stays.
  def test_sort_by_in_a_walk_of_the_same_array_plays_as_ruby_does
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop do
        sparks << Spark.new(1, 2, 3) if sparks.empty?
        sparks.each { |_s| sparks.sort_by!(&:y) }
      end
    end

    assert_equal [[1, 2, 3]], live_sparks(player)
  end

  # A `sort_by!` block of any number the game works out is asked of each thing, as Ruby asks it.
  def test_sort_by_a_block_that_is_not_one_field_plays_as_ruby_does
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop do
        sparks << Spark.new(1, 2, 3) if sparks.empty?
        sparks << Spark.new(0, 0, 0) if sparks.size == 1
        sparks.sort_by! { |s| s.x + s.y }
      end
    end

    assert_equal [[0, 0, 0], [1, 2, 3]], things_in(player, :sparks, Spark)
  end

# `sort!` with no block compares two Structs, which Ruby cannot do: with one Struct in the Array it
# asks nothing and sorts, and with two the game stops as Ruby raises ArgumentError.
  def test_sort_with_no_block_on_one_thing_plays_and_on_two_stops
    player = played(frames: 1) do
      sparks = Array.new(capacity: 4)
      game_loop do
        sparks << Spark.new(1, 2, 3) if sparks.empty?
        sparks.sort!
      end
    end
    assert_equal [[1, 2, 3]], things_in(player, :sparks, Spark)

    error = assert_raises(VBlank::IR::ProgramError) do
      played(frames: 2) do
        sparks = Array.new(capacity: 4)
        game_loop { sparks << Spark.new(1, 2, 3); sparks.sort! }
      end
    end
    assert_match(/comparison of Spark with Spark failed/, error.message)
  end

  def test_drawn_as_on_a_struct_with_no_place_is_refused
    error = assert_raises(VBlank::BuildError) do
      played(frames: 1) do
        Flag.class_eval { drawn_as :drop }
      end
    end

    assert_match(/has no `x` or `y`/, error.message)
  end

  # A drawn thing moves as the game plays, and a Data never changes, so it was never drawn.
  def test_drawn_as_on_a_data_is_refused_saying_to_write_a_struct
    error = assert_raises(VBlank::BuildError) do
      played(frames: 1) do
        Data.define(:x, :y) { drawn_as :drop }
      end
    end

    assert_match(/a Data never changes.*`Struct\.new`/m, error.message)
  end

  # An Array of Structs blocked by a background stops each thing at its walls, as a pool's
  # `blocked_by` does: a drop stepping right a pixel a pass stops against the wall at x 16.
  def test_an_array_of_structs_blocked_by_a_background_stops_at_its_walls
    player = played(frames: 20) do
      screen :tiled
      image(:drop, "#" => :green) { "########\n" * 8 }
      image(:wall, "#" => :red) { "########\n" * 8 }
      tiles :walls, "#" => :wall, solid: ["#"]
      room = background :room, tiles: :walls, map: ["  #   ", "      "]
      drops = Array.new(capacity: 2)
      drops.blocked_by(room)
      started = 0
      game_loop do
        if started == 0
          drops << Drop.new(0, 0)
          started = 1
        end
        drops.each { |d| d.x += 1 if d.can_move?(:right) }
      end
    end

    assert_equal [8], player.pool(:drops, :x).compact
  end

  # Every thing of an Array of Structs moved to another layer at once, as a pool's `put_in_layer`
  # does: a red guard drawn in front of a blue arch goes behind it, so its pixel under the arch
  # shows the arch.
  def test_an_array_of_structs_put_in_another_layer_moves_every_thing
    shown = %i[upper walking].map do |where|
      played(frames: 3) do
        screen :tiled, backdrop: :black
        image(:arch, "#" => :blue) { (["#" * 8] * 8).join("\n") }
        image(:guy, "#" => :red) { (["#" * 16] * 8).join("\n") }
        tiles :arches, "#" => :arch
        layers :walking, :scenery, :upper
        layer(:scenery) { background :arch_bg, tiles: :arches, map: (0...18).map { ("#" * 13) + (" " * 7) } }
        guards = Array.new(capacity: 4)
        started = 0
        game_loop do
          if started == 0
            guards << LayeredGuard.new(96, 64)
            started = 1
          end
          guards.put_in_layer where
        end
      end.screen.pixel(100, 66)
    end

    assert_equal [VBlank::Graphics::Color.resolve(:red), VBlank::Graphics::Color.resolve(:blue)], shown
  end

  # An Array of Structs takes a place in `draw_in_order` as the pool it is: a green hero made
  # after the Array is in front of a red drop by the order they are made in, and the order puts
  # the drop in front, since it stands lower on the screen.
  def test_an_array_of_structs_is_drawn_in_order_with_a_sprite
    player = played(frames: 2 + framework_drawing_lag) do
      screen :tiled, backdrop: :black
      image(:drop, "#" => :red) { "########\n" * 8 }
      image(:hero, "#" => :green) { "########\n" * 8 }
      drops = Array.new(capacity: 2)
      hero = sprite :hero, at: [10, 20]
      draw_in_order hero, drops
      started = 0
      game_loop do
        if started == 0
          drops << Drop.new(10, 24)
          started = 1
        end
      end
    end

    assert_equal VBlank::Graphics::Color.resolve(:red), player.screen.pixel(12, 25)
  end

  # A save keeps an Array of Structs as it keeps the pool it is: the first pass puts a spark in
  # at x 5 and saves, the second moves it to 9, and the third loads, putting it back at 5.
  def test_a_save_keeps_an_array_of_structs
    player = played(frames: 3) do
      sparks = Array.new(capacity: 4)
      files = save_data(:file) { keep sparks }
      pass = 0
      game_loop do
        pass += 1
        if pass == 1
          sparks << Spark.new(5, 0, 0)
          files[0].save
        end
        sparks.each { |s| s.x = 9 } if pass == 2
        files[0].load if pass == 3
      end
    end

    assert_equal [[5]], things_in(player, :sparks, Spark, :x)
  end

  # A game that wrote an Array of Structs is told about the Array it wrote, never a `pool` line.
  def test_a_picture_not_made_yet_is_refused_naming_the_array
    error = assert_raises(ArgumentError) do
      played(frames: 1) do
        screen :tiled
        drops = Array.new(capacity: 4)
        game_loop { drops << Drop.new(1, 2) }
      end
    end

    assert_match(/Array `drops`/, error.message)
    refute_match(/pool :/, error.message)
  end

  # `draw_with` is a thing of a drawn Array's, and a Struct not drawn has no such method: Ruby's own
  # error.
  def test_other_colours_for_things_that_draw_nothing_are_rubys_no_method_error
    error = assert_raises(VBlank::IR::ProgramError) do
      played(frames: 1) do
        screen :tiled
        image :brick, "#" => :orange do
          "########\n" * 8
        end
        tiles :ground, "#" => :brick
        background :level, tiles: :ground, map: "##########"
        colors :hurt, %i[transparent red]
        sparks = Array.new(capacity: 4)
        game_loop do
          sparks << Spark.new(1, 2, 3)
          sparks.each { |s| s.draw_with :hurt }
        end
      end
    end

    assert_match(/undefined method 'draw_with' for an instance of Spark/, error.message)
  end
end
