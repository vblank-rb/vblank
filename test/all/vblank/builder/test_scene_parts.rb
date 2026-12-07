# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that shows a block, for the scene it is made for.
class SceneBlock
  def initialize(game, at, picture: :block, start: nil)
    @sprite = game.sprite(picture, at: at)
    start&.call(@sprite)
    @steps = 0
  end

  attr_reader :sprite, :steps

  def step = @steps += 1
end

# A part that keeps the number it was given.
class SceneNumber
  def initialize(given) = @given = given
  attr_reader :given
end

# in_scene: what setup declares for a scene, played on both front ends and held to the same lines at the top of the
# scene's own body.
class TestSceneParts < Minitest::Test
  include RubyAnswers

  SPOT = [44, 44].freeze
  OTHER = [84, 44].freeze

  # --- what is declared is the scene's ---

  # +declare+ is how the scene's part is declared: in setup (`:in_scene`), or, the answer key, in the scene's body.
  def test_a_sprite_is_on_screen_while_its_scene_is
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        in_scene(:play) { SceneBlock.new(self, [40, 40]) } if how == :in_scene
        scene(:title) { state = 1 if step == 3 }
        scene(:play) do
          sprite :block, at: [40, 40] if how == :body
          state = 0 if step == 6
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    assert_alike(game, 10, [SPOT])
    assert_equal [true, false], red_on(:rewritten, 10, SPOT, &game.call(:in_scene)).uniq.sort_by(&:to_s).reverse
  end

  def test_a_background_and_text_are_on_screen_while_their_scene_is
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :blue, :water)
        tiles :ground, "#" => :block
        tiles :sea, "~" => :water
        step = 0
        state = 0
        if how == :in_scene
          in_scene(:title) { background :sky, tiles: :sea, map: "~~~~~~~~\n~~~~~~~~" }
          in_scene(:play) do
            background :floor, tiles: :ground, map: "########\n########"
            draw_text "I", 80, 40, :white
          end
        end
        scene(:title) do
          background :sky, tiles: :sea, map: "~~~~~~~~\n~~~~~~~~" if how == :body
          state = 1 if step == 3
        end
        scene(:play) do
          if how == :body
            background :floor, tiles: :ground, map: "########\n########"
            draw_text "I", 80, 40, :white
          end
          state = 0 if step == 6
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    spots = [[4, 4], [4, 12], *(80..87).map { |x| [x, 43] }]
    seen = assert_alike(game, 10, spots)
    assert_operator seen.uniq.size, :>=, 2
    assert seen.any? { |colors| colors.drop(2).include?(VBlank::Graphics::Color.resolve(:white)) }, "the text is never shown"
  end

  def test_a_sprite_of_a_painted_screen_is_put_on_the_picture_and_taken_off_again
    game = lambda do |how|
      proc do
        screen :bitmap
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        walker = nil
        walker = in_scene(:play) { sprite(:block, at: [40, 40]) } if how == :in_scene
        clear_screen :blue
        scene(:title) { state = 1 if step == 3 || step == 10 }
        scene(:play) do
          walker = sprite(:block, at: [40, 40]) if how == :body
          walker.x += 8
          state = 0 if step == 6
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    spots = [[44, 44], [52, 44], [60, 44], [68, 44], [76, 44]]
    assert_operator assert_alike(game, 14, spots, fronts: %i[rewritten]).uniq.size, :>=, 3
  end

  # A game on a painted screen, whose title is on one of tiles.
  def test_a_scene_has_a_screen_of_its_own
    game = lambda do |how|
      proc do
        screen :bitmap
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        in_scene(:title) { screen :tiled; sprite :block, at: [80, 40] } if how == :in_scene
        scene(:title) do
          screen :tiled if how == :body
          sprite :block, at: [80, 40] if how == :body
          state = 1 if step == 4
        end
        scene(:play) do
          screen :bitmap
          clear_screen :blue
          state = 0 if step == 8
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    assert_operator assert_alike(game, 12, [SPOT, OTHER, [4, 4]]).uniq.size, :>=, 3
  end

  # --- how the scene is picked ---

  # What picks the scenes of #picked_game, and the state :play is up for.
  PICKS = %i[case_of_two hash name declared_later].freeze

  PICKS.each do |pick|
    define_method(:"test_a_scene_picked_by_#{pick}_has_its_part") do
      (pick == :hash ? %i[rewritten] : %i[rewritten compiled]).each do |front_end|
        assert_equal [true, false], red_on(front_end, 12, SPOT, &picked_game(pick)).uniq.sort_by(&:to_s).reverse, "#{pick}, #{front_end}"
        assert_equal shown_as_picked, red_on(front_end, 12, SPOT, &picked_game(pick)), "#{pick}, #{front_end}"
      end
    end
  end

  # A title, then the scene that has the block, and the title again.
  private def picked_game(pick)
    case pick
    when :case_of_two
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        in_scene(:play) { sprite :block, at: [40, 40] }
        scene(:title) { state = 2 if step == 3 }
        scene(:play) do
          state = 3 if step == 5
          state = 0 if step == 7
        end
        game_loop do
          case state
          when 0 then call :title
          when 2, 3 then call :play
          end
          step += 1
        end
      end
    when :hash
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        state = var :state, 0
        in_scene(:play) { sprite :block, at: [40, 40] }
        scene(:title) { state.store! 2 if step == 3 }
        scene(:play) do
          state.store! 3 if step == 5
          state.store! 0 if step == 7
        end
        game_loop do
          call({ 0 => :title, 2 => :play, 3 => :play }, number: state)
          step += 1
        end
      end
    else
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        mode = :title
        scene(:title) { mode = :play if step == 3 } unless pick == :declared_later
        in_scene(:play) { sprite :block, at: [40, 40] }
        scene(:title) { mode = :play if step == 3 } if pick == :declared_later
        scene(:play) { mode = :title if step == 7 }
        game_loop do
          call mode
          step += 1
        end
      end
    end
  end

  # The answer key: the sprite declared in the scene's body.
  private def shown_as_picked
    red_on(:rewritten, 12, SPOT) do
      screen :tiled
      TestSceneParts.block_picture(self)
      step = 0
      state = 0
      scene(:title) { state = 2 if step == 3 }
      scene(:play) do
        sprite :block, at: [40, 40]
        state = 0 if step == 7
      end
      game_loop do
        case state
        when 0 then call :title
        when 2 then call :play
        end
        step += 1
      end
    end
  end

  # --- the block ---

  def test_the_block_is_run_at_once_in_order_and_gives_its_answer
    both do |front_end|
      made = []
      answer = nil
      built_program(front_end) do
        screen :tiled
        TestSceneParts.block_picture(self)
        made << :before
        answer = in_scene(:play) do
          made << :in
          sprite :block, at: [40, 40]
          :answer
        end
        made << :after
        in_scene(:play) { made << :again }
        step = 0
        scene(:play) { step += 1 }
        mode = :play
        game_loop { call mode; mode = :play if step == 2 }
      end
      assert_equal %i[before in after again], made.first(4), front_end
      assert_equal :answer, answer, front_end
    end
  end

  def test_what_is_thrown_out_of_a_block_puts_the_builder_back
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :tiled
      TestSceneParts.block_picture(self)
      tiles :ground, "#" => :block
      scene(:play) {}
      begin
        in_scene(:play) { screen :bitmap; raise "stop" }
      rescue RuntimeError
        nil
      end
      catch(:out) { in_scene(:play) { throw :out } }
      [1].each { in_scene(:play) { break } }
      background :floor, tiles: :ground, map: "#" # still on the tiled screen, and no scene's
      var :state, 0
      game_loop { call({ 0 => :play }, number: :state) }
      finalize_program
    end
    floor = builder.program.walk.find { |node| node.kind == :background }

    assert_nil floor.scene
  end

  # What an error or a block's own screen line leaves behind it: the game's screen, and no test open.
  def test_a_block_leaves_the_game_its_own_screen
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      TestSceneParts.block_picture(self)
      in_scene(:play) { screen :tiled }
      in_scene(:play) { sprite :block, at: [40, 40] } # the second block goes on with the scene's screen
      sprite :block, at: [80, 40]
      in_scene(:other) { screen :bitmap, tear_free: true }
    end
    kinds = builder.sprites.map(&:class)

    assert_equal [VBlank::DSL::Sprite], kinds # the block's own is the console's
    assert_equal 1, builder.screen_pages
    error = assert_raises(ArgumentError) { builder.instance_eval { screen :bitmap, pixel_size: 2 } }
    assert_match(/must be on the game's first `screen` line/, error.message)
  end

  def test_an_error_under_a_test_leaves_none_open
    seen = pictures(:rewritten, 4, (80..87).map { |x| [x, 43] }) do
      screen :tiled
      TestSceneParts.block_picture(self)
      step = 0
      mode = :play
      begin
        in_scene(:play) do
          if step > 90
            step += 1
          end
        end
      rescue ArgumentError
        nil
      end
      draw_text "I", 80, 40, :white
      scene(:play) { step += 1 }
      game_loop { call mode; mode = :play }
    end
    assert_includes seen.last, VBlank::Graphics::Color.resolve(:white)
  end

  # A part made in a block is given what one made above the game loop is given: the number setup holds, which today's front end
  # reads as it is later. Never the number of the scene's first pass.
  def test_a_part_is_given_what_a_part_made_above_the_game_loop_is
    both do |front_end|
      numbers = %i[in_scene above].map do |how|
        player = game_player.run(built_program(front_end) do
          screen :tiled
          TestSceneParts.block_picture(self)
          step = 0
          seen = 0
          speed = 3
          mode = :title
          sprite :block, at: [0, 0]
          part = in_scene(:play) { SceneNumber.new(speed) } if how == :in_scene
          part = SceneNumber.new(speed) if how == :above
          scene(:title) { mode = :play if step == 3 }
          scene(:play) { seen = part.given }
          game_loop do
            speed = 9 if step == 1
            call mode
            step += 1
          end
        end, frames: 8)
        player[:seen]
      end
      assert_equal 1, numbers.uniq.size, front_end
      assert_equal 3, numbers.first if front_end == :compiled
    end
  end

  # --- order ---

  # Red is declared above white here and shown behind it: by line, whoever declares them.
  def test_sprites_are_in_front_of_each_other_by_line
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :white, :over)
        TestSceneParts.block_picture(self, :green, :own)
        mode = :play
        if how == :in_scene
          in_scene(:play) do
            sprite :block, at: [40, 40]
            sprite :block, at: [80, 40]
          end
        end
        sprite :over, at: [40, 40] if how == :in_scene
        sprite :block, at: [40, 40] unless how == :in_scene
        sprite :over, at: [40, 40] unless how == :in_scene
        scene(:play) do
          sprite :block, at: [80, 40] unless how == :in_scene
          sprite :own, at: [80, 40]
        end
        game_loop { call mode; mode = :play }
      end
    end
    both do |front_end|
      assert_equal %i[white green].map { |name| VBlank::Graphics::Color.resolve(name) },
                   pictures(front_end, 4, [SPOT, OTHER], &game.call(:in_scene)).last, front_end
    end
    assert_alike(game, 4, [SPOT, OTHER])
  end

  def test_a_layer_in_a_block_puts_what_it_holds_where_the_game_names_it
    game = lambda do |how|
      proc do
        screen :tiled
        layers :behind, :front
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :white, :over)
        mode = :play
        in_scene(:play) { layer(:front) { sprite :block, at: [40, 40] } } if how == :in_scene
        layer(:behind) { sprite :over, at: [40, 40] }
        scene(:play) { layer(:front) { sprite :block, at: [40, 40] } if how == :body }
        game_loop { call mode; mode = :play }
      end
    end
    assert_equal [RED], assert_alike(game, 4, [SPOT]).last
  end

  # --- how something starts ---

  STARTS = {
    hide: ->(sprite) { sprite.hide },
    move_to: ->(sprite) { sprite.move_to(80, 40) }
  }.freeze

  # From the first frame the scene shows, and the next time the scene comes up.
  def test_a_sprite_starts_as_the_block_sets_it
    both do |front_end|
      shown = STARTS.to_h do |name, start|
        seen = pictures(front_end, 14, [SPOT, OTHER]) do
          screen :tiled
          TestSceneParts.block_picture(self)
          step = 0
          mode = :title
          in_scene(:play) { SceneBlock.new(self, [40, 40], start: start) }
          scene(:title) { mode = :play if step == 2 || step == 9 }
          scene(:play) { mode = :title if step == 5 }
          game_loop do
            call mode
            step += 1
          end
        end
        [name, seen.map { |colors| colors.map { |color| color == RED } }.uniq]
      end
      assert_equal({ hide: [[false, false]], move_to: [[false, false], [false, true]] }, shown, front_end)
    end
  end

  # A scene's scroll and colours hold when it comes back; start_over puts back what was declared.
  def test_a_background_starts_scrolled_and_start_over_puts_a_sprite_back_as_declared
    both do |front_end|
      seen = pictures(front_end, 14, [[4, 4], SPOT]) do
        screen :tiled
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :blue, :water)
        tiles :ground, "#" => :block, "." => :water
        step = 0
        mode = :play
        in_scene(:play) do
          background(:floor, tiles: :ground, map: ".#").scroll_to 8, 0
          sprite(:block, at: [40, 40]).hide
        end
        scene(:play) do
          start_over :play if step == 5
        end
        game_loop do
          call mode
          mode = :play
          step += 1
        end
      end
      assert seen.drop(2).all? { |floor, _| floor == RED }, "the floor is not scrolled, #{front_end}"
      assert_equal [false, true], seen.drop(2).map { |_, spot| spot == RED }.uniq, front_end
    end
  end

  # A sprite painted into the picture is hidden, and shown, as a block sets it.
  def test_a_painted_sprite_starts_as_the_block_sets_it
    both do |front_end|
      seen = pictures(front_end, 8, [SPOT, OTHER]) do
        screen :bitmap
        TestSceneParts.block_picture(self)
        step = 0
        mode = :play
        in_scene(:play) do
          sprite(:block, at: [40, 40]).hide
          sprite(:block, at: [80, 40], shown: false).show
        end
        clear_screen :blue
        scene(:play) { step += 1 }
        game_loop { call mode; mode = :play }
      end
      assert_equal [VBlank::Graphics::Color.resolve(:blue), RED], seen.last, front_end
    end
  end

  # --- Arrays and variables ---

  def test_a_list_filled_in_a_block_is_filled_one_time_and_start_over_empties_it
    both do |front_end|
      sizes = []
      player = game_player
      player.each_vblank { sizes << player[:size] }
      player.run(built_program(front_end) do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        size = 0
        mode = :play
        trail = nil
        in_scene(:play) do
          trail = list(:trail, capacity: 8)
          3.times { |at| trail.push at }
          sprite :block, at: [40, 40]
        end
        scene(:play) do
          start_over :play if step == 5
          size = trail.length
        end
        game_loop do
          call mode
          mode = :play
          step += 1
        end
      end, frames: 9)
      assert_equal [0, 3, 3, 3, 3, 3, 0, 0, 0], sizes, front_end
    end
  end

  Spark = Struct.new(:x, :y)

  # Full on the scene's first pass; a part kept with ||= fills it on that pass, so its things show a frame later where
  # the console draws the pass before (framework_drawing_lag).
  def test_an_array_of_sprites_is_full_on_the_scenes_first_pass
    first = %i[in_scene body].to_h do |how|
      shown = red_on(:rewritten, 8, SPOT) do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        mode = :title
        sparks = nil
        in_scene(:play) { sparks = pool(:spark, image: :block, x: 0, y: 0, capacity: 2); sparks.spawn(x: 40, y: 40) } if how == :in_scene
        scene(:title) { mode = :play if step == 2 }
        scene(:play) do
          if how == :body
            sparks = pool(:spark, image: :block, x: 0, y: 0, capacity: 2)
            sparks.spawn(x: 40, y: 40) if sparks.count == 0
          end
        end
        game_loop do
          call mode
          step += 1
        end
      end
      [how, shown.index(true)]
    end
    assert_equal framework_drawing_lag, first[:body] - first[:in_scene]
  end

  # --- sound ---

  def test_a_song_declared_in_a_block_is_played_by_the_scene
    heard = [%i[in_scene rewritten], %i[in_scene compiled], %i[body rewritten]].map do |how, front_end|
      player = game_player
      playing = []
      player.each_vblank { playing << player.music_playing }
      player.run(built_program(front_end) do
        screen :tiled
        TestSceneParts.block_picture(self)
        enable_sound
        tune = proc { tempo 120; voice(:lead) { note :C4, :quarter; note :E4, :quarter } }
        step = 0
        mode = :title
        sprite :block, at: [0, 0]
        in_scene(:play) { song(:tune, &tune) } if how == :in_scene
        song(:tune, &tune) if how == :body
        scene(:title) { mode = :play if step == 2 }
        scene(:play) { play_song :tune if step == 3 }
        game_loop do
          call mode
          step += 1
        end
      end, frames: 10)
      playing
    end
    assert_equal 1, heard.uniq.size
    assert_equal [nil, :tune], heard.first.uniq
  end

  # --- more than the block's own lines reach what it declared ---

  # A mark over the block's sprite, declared below it, and the sprite shown from the game loop.
  def test_what_is_declared_after_it_follows_the_scene_too
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :white, :arrow)
        step = 0
        mode = :title
        walker = nil
        walker = in_scene(:play) { sprite(:block, at: [40, 40], shown: false) } if how == :in_scene
        mark over: walker, with: :arrow if how == :in_scene
        scene(:title) { mode = :play if step == 2 }
        scene(:play) do
          walker = sprite(:block, at: [40, 40], shown: false) if how == :body
          mark over: walker, with: :arrow if how == :body
          walker.show if how == :body && step == 5
          mode = :title if step == 7
        end
        game_loop do
          walker.show if how == :in_scene && step == 5
          call mode
          step += 1
        end
      end
    end
    seen = assert_alike(game, 12, [SPOT, [44, 36]])
    assert_includes seen, [RED, VBlank::Graphics::Color.resolve(:white)]
  end

  # One name for a background of each of two scenes.
  def test_two_scenes_blocks_can_declare_a_background_of_one_name
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :blue, :water)
        tiles :ground, "#" => :block, "." => :water
        step = 0
        mode = :title
        if how == :in_scene
          in_scene(:title) { background(:floor, tiles: :ground, map: "##..").scroll_to 8, 0 }
          in_scene(:play) { background(:floor, tiles: :ground, map: "..##") }
        end
        scene(:title) do
          background(:floor, tiles: :ground, map: "##..").scroll_to 8, 0 if how == :body && step == 0
          background(:floor, tiles: :ground, map: "##..") if how == :body && step < 0
          mode = :play if step == 3
        end
        scene(:play) { background(:floor, tiles: :ground, map: "..##") if how == :body }
        game_loop do
          call mode
          step += 1
        end
      end
    end
    both do |front_end|
      seen = pictures(front_end, 8, [[4, 4], [12, 4]], &game.call(:in_scene))
      blue = VBlank::Graphics::Color.resolve(:blue)
      assert_includes seen, [RED, blue], front_end # the title's, scrolled by a tile
      assert_equal [blue, RED], seen.last, front_end # the play's, still scrolled: one name's view is one
    end
  end

  # Tiles the block paints are shown while its scene is, and the title's own picture stays as it is until then.
  def test_tiles_painted_in_a_block_are_shown_with_their_scene
    both do |front_end|
      seen = pictures(front_end, 10, [[4, 4]]) do
        screen :tiled
        TestSceneParts.block_picture(self, :blue, :water)
        tiles :sea, "~" => :water
        colors :ink, %i[transparent red]
        step = 0
        mode = :title
        in_scene(:title) { background :sky, tiles: :sea, map: "~" }
        in_scene(:play) do
          paper = canvas :paper, width: 8, height: 8, colors: :ink
          paper.clear :red
          paper.changed
          paper.changed now: true
          background :page, tiles: :paper, map: paper.cells
        end
        scene(:title) { mode = :play if step == 3 }
        scene(:play) { mode = :title if step == 6 }
        game_loop do
          call mode
          step += 1
        end
      end
      blue = VBlank::Graphics::Color.resolve(:blue)
      assert_equal [[blue], [RED], [blue]], seen.drop(1).chunk_while { |one, other| one == other }.map(&:first), front_end
    end
  end

  # Sprite tiles the block loads as the game starts are the sprite's when its scene comes up, whatever a scene before it showed.
  def test_sprite_tiles_loaded_in_a_block_are_there_when_their_scene_comes_up
    both do |front_end|
      seen = pictures(front_end, 12, [SPOT, OTHER]) do
        screen :tiled
        colors :ink, %i[transparent red]
        %i[blue green white yellow].each { |color| TestSceneParts.block_picture(self, color, color) }
        image(:art, colors: :ink, "#" => :red) { "################\n" * 8 }
        step = 0
        mode = :title
        in_scene(:title) { %i[blue green white yellow].each_with_index { |color, n| sprite color, at: [80, 40 + (n * 8)] } }
        in_scene(:play) do
          walker = sprite_tiles :walker_tiles, count: 2, colors: :ink
          image :walker, tiles_from: :walker_tiles, pieces: [[0, 0, 0], [8, 0, 1]]
          walker.copy_from :art, at: 0, count: 2, to: 0
          sprite :walker, at: [40, 40]
        end
        scene(:title) { mode = :play if step == 3 || step == 8 }
        scene(:play) { mode = :title if step == 6 }
        game_loop do
          call mode
          step += 1
        end
      end
      assert_equal [[false, true], [true, false], [false, true], [true, false]],
                   seen.drop(2).map { |walker, title| [walker == RED, title == VBlank::Graphics::Color.resolve(:blue)] }
                       .chunk_while { |one, other| one == other }.map(&:first), front_end
    end
  end

  # --- what is refused ---

  # Each is a game that is complete but for +block+, run where its setup is, and what else it is told to write.
  private def refused_with(phrase, in_body: false, below: nil, loop_body: nil, &block)
    both do |front_end|
      error = assert_raises(ArgumentError, VBlank::BuildError, phrase.inspect) do
        built_program(front_end) do
          screen :tiled
          layers :one, :two
          TestSceneParts.block_picture(self)
          tiles :ground, "#" => :block
          mode = :play
          instance_exec(&block)
          scene(:play) do
            in_scene(:play) { 1 } if in_body
            mode = :play
          end
          scene(:never) {}
          # Only a game that is told to has a line below the loop, which the compiler refuses on its own.
          if below
            game_loop { call mode }
            instance_exec(&below)
          else
            game_loop do
              call mode
              mode = :play
              in_scene(:play) { 1 } if loop_body
            end
          end
        end
      end
      assert_match phrase, error.message, front_end
      assert_match(/To fix this/, error.message, front_end)
    end
  end

  def test_a_bad_use_is_refused
    refused_with(/`in_scene` needs a block/) { in_scene(:play) }
    refused_with(/`in_scene` was given "play". It needs the name of a scene/) { in_scene("play") { 1 } }
    refused_with(/was given more than one scene/) { in_scene(:play, :never) { 1 } }
    refused_with(/`in_scene\(:never\)` is inside `in_scene\(:play\)`/) { in_scene(:play) { in_scene(:never) { 1 } } }
    refused_with(/is inside `layer :one`/) { layer(:one) { in_scene(:play) { 1 } } }
    # Today's front end says the verb is below the loop, and the compiler that the line is.
    refused_with(/below `game_loop`/, below: proc { in_scene(:play) { 1 } }) { 1 }
    refused_with(/`in_scene\(:gone\)` at test_scene_parts.rb:\d+ names a scene that the game does not declare/) { in_scene(:gone) { 1 } }
  end

  def test_a_scene_that_is_never_picked_is_refused
    both do |front_end|
      error = assert_raises(ArgumentError) do
        built_program(front_end) do
          screen :tiled
          TestSceneParts.block_picture(self)
          state = 0
          in_scene(:gone) { sprite :block, at: [0, 0] }
          scene(:play) { state = 1 }
          scene(:gone) { state = 0 }
          game_loop do
            case state
            when 0, 1 then call :play
            end
          end
        end
      end
      assert_match(/`in_scene\(:gone\)` at .* is for a scene that the game loop never picks.*To fix this, pick the scene/, error.message, front_end)
    end
  end

  # The compiler names its own line first; both name what to do.
  def test_it_is_refused_in_game_code
    played = /in_scene.*in code that runs as the game plays/
    refused_with(played, loop_body: true) { 1 }
    refused_with(played, in_body: true) { 1 }
    refused_with(played) { func(:late) { in_scene(:play) { 1 } } }
  end

  def test_what_a_scene_puts_up_new_is_refused_to_be_changed
    change = /changes a background that the scene puts up as declared each time it starts, so the change is lost/
    refused_with(change) { in_scene(:play) { background(:floor, tiles: :ground, map: "##").set_tile(0, 0, "#") } }
    refused_with(change) { in_scene(:play) { background(:floor, tiles: :ground, map: { a: "##", b: "#" }).show_map(:b) } }
    refused_with(change) { in_scene(:play) { background(:floor, tiles: :ground, map: "##").hide } }
    refused_with(change) { in_scene(:play) { background(:floor, tiles: :ground, map: "##").show_only_inside(0, 0, 8, 8) } }
  end

  def test_a_refusal_names_the_line_and_where_it_goes
    refused_with(/A line in `in_scene\(:play\)` draws, or changes the picture \(at test_scene_parts.rb:\d+\).*put the line in `scene :play`/) do
      in_scene(:play) { fill_rect 0, 0, 8, 8, :red }
    end
    refused_with(/`layers` is in `in_scene\(:play\)`.*put the line above `in_scene`, outside its block/) do
      in_scene(:play) { layers :three }
    end
  end

  # What a block declares is made for the kind of screen there is at its line.
  def test_another_kind_of_screen_after_it_is_refused
    both do |front_end|
      below = assert_raises(ArgumentError) do
        built_program(front_end) do
          TestSceneParts.block_picture(self)
          mode = :play
          in_scene(:play) { sprite :block, at: [0, 0] }
          screen :tiled
          scene(:play) { 1 }
          game_loop { call mode; mode = :play }
        end
      end
      assert_match(/is above the game's `screen :tiled` line.*put the `screen` line above `in_scene`/, below.message, front_end)
      in_body = assert_raises(ArgumentError) do
        built_program(front_end) do
          screen :tiled
          TestSceneParts.block_picture(self)
          mode = :play
          in_scene(:play) { sprite :block, at: [0, 0] }
          scene(:play) { screen :bitmap }
          game_loop { call mode; mode = :play }
        end
      end
      assert_match(/`scene :play` has a `screen :bitmap` line, and.*put the `screen` line first in the `in_scene` block/, in_body.message, front_end)
    end
  end

  # A computer's build of a game whose scene asks a size of screen: the block's line is the scene's, each time it runs.
  def test_a_scenes_own_size_is_asked_in_its_block
    sized = lambda do |&block|
      builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(for_computer: true), screen_as_asked: true)
      builder.instance_eval do
        screen :bitmap, size: [320, 200]
        var :state, 0
        instance_exec(&block)
        scene(:other) { screen :bitmap }
        game_loop { call({ 0 => :play, 1 => :other }, number: :state) }
      end
      builder.finalize_program
      builder.program
    end
    program = sized.call do
      in_scene(:play) { screen :bitmap, size: [240, 160] }
      scene(:play) { clear_screen :blue }
    end
    play = program.children.find { |node| node.kind == :func && node.name == :_scene_play }
    assert_equal [[240, 160]], play.children.select { |node| node.kind == :screen }.map(&:shown_size)
    assert(play.children.any? { |node| node.kind == :set && node.var == VBlank::IR::Nodes::Program::SHOWN_SCREEN_VARIABLE })

    error = assert_raises(ArgumentError) do
      sized.call do
        in_scene(:play) { screen_width }
        scene(:play) { screen :bitmap, size: [240, 160] }
      end
    end
    assert_match(/The scene reads the screen's size \(`screen_width`\) before/, error.message)
  end

  # A block is run one time, while the game is built: on the plain Ruby compiler a test or a loop on a number the game
  # changes is decided then, so today's front end, which would ask it on every pass, refuses it.
  def test_a_test_or_a_loop_on_a_game_number_is_refused
    shapes = {
      if: -> { sprite(:block, at: [40, 40]) if TestSceneParts.level(self) == 1 },
      times: -> { TestSceneParts.level(self).times { |at| sprite(:block, at: [at * 8, 40]) } },
      case: -> { case TestSceneParts.level(self) when 1 then sprite(:block, at: [40, 40]) end },
      ternary: -> { sprite(:block, at: [TestSceneParts.level(self) == 1 ? 40 : 80, 40]) }
    }
    shapes.each do |shape, line|
      error = assert_raises(ArgumentError, shape.to_s) do
        built_program(:rewritten) do
          screen :tiled
          TestSceneParts.block_picture(self)
          mode = :play
          in_scene(:play) { instance_exec(&line) }
          scene(:play) { mode = :play }
          game_loop { call mode }
        end
      end
      assert_match(/A test or a loop in `in_scene\(:play\)` reads a number that the game changes.*put the line in `scene :play`/, error.message, shape)
    end
  end

  # The level a game keeps, for the shapes above: a game variable on today's front end.
  def self.level(game) = game.var(:level, 1)

  def self.block_picture(game, color = :red, name = :block)
    game.instance_eval { image(name, "#" => color) { "########\n" * 8 } }
  end

  private def both(&) = %i[rewritten compiled].each(&)

  # +game+, given how the scene's part is declared, shows the same at +spots+ as each of +passes+ passes begins, on each front
  # end, made in setup and made in the scene's body. Gives what it shows.
  private def assert_alike(game, passes, spots, fronts: %i[rewritten compiled])
    body = pictures(:rewritten, passes, spots, &game.call(:body))
    fronts.each { |front_end| assert_equal body, pictures(front_end, passes, spots, &game.call(:in_scene)), front_end }
    body
  end

  # Is the pixel at +spot+ red, as each of +passes+ passes begins?
  private def red_on(front_end, passes, spot, &game)
    pictures(front_end, passes, [spot], &game).map { |colors| colors.first == RED }
  end

  RED = VBlank::Graphics::Color.resolve(:red)

  private def pictures(front_end, passes, spots, &game)
    player = game_player
    seen = []
    player.each_vblank { seen << spots.map { |x, y| player.screen.pixel(x, y) } }
    player.run(built_program(front_end, &game), frames: passes)
    seen
  end
end
