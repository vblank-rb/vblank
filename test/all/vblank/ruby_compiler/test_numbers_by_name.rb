# frozen_string_literal: true

require "test_helper"

# A verb handed the name of a number (`roll :hearts, 1..6`, `draw_rect_at :left, 20, ...`) writes or
# reads the plain number of that name (VBlank::RubyCompiler::NamedNumbers). The forms Ruby can
# answer are in test_plain_ruby_answers.rb. Here are the shapes plain Ruby cannot run, and a test
# that every public verb that writes a number by name is played by one of these games.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestNumbersByName < Minitest::Test
  # Every public verb that writes the number it is given the name of, and the test that plays it.
  # A verb of this list that a game cannot call is refused, which its test asserts.
  PLAYED_BY = {
    clamp_variable!: :test_clamp_variable_holds_the_number_of_that_name,
    copy_variable!: :test_copy_variable_writes_the_number_of_that_name,
    repeat_counting_in: :test_verbs_the_walk_refuses_are_refused,
    roll: :test_roll_writes_a_local_first_set_in_the_loop,
    write_decrease: :test_verbs_the_walk_refuses_are_refused,
    write_increase: :test_verbs_the_walk_refuses_are_refused,
    write_value: :test_verbs_the_walk_refuses_are_refused
  }.freeze

  PROBE = :probed_number

  WHITE = VBlank::Graphics::Color.resolve(:white)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  # What each place of a verb is tried with: the name, or what a verb often takes beside one.
  PROBE_ARGUMENTS = [PROBE, 1, (0..9).freeze, 9].freeze

  # A verb added later that writes a name it is given is found here, and fails until a game plays
  # it: nothing else says the compiler has seen it.
  def test_every_public_verb_that_writes_a_number_by_name_is_played_here
    found = public_verbs.select { |verb| writes_name_given?(verb) }

    assert_equal PLAYED_BY.keys.sort, found.sort,
                 "a public verb writes the number it is given the name of. Play it in a game here, " \
                 "where a plain number of that name must read what the verb wrote, and add it to PLAYED_BY."
    PLAYED_BY.each_value { |test| assert_respond_to self, test }
  end

  def test_roll_writes_a_local_first_set_in_the_loop
    player = play do
      seen = 0
      other = 0
      game_loop do
        hearts = 3
        roll :hearts, 9..9
        seen = hearts
        lives = 3
        roll :lives, 7..7 if seen > 0
        other = lives
      end
    end

    assert_equal [9, 7], [player[:seen], player[:other]]
  end

  def test_roll_writes_a_local_of_a_method_of_the_game
    player = play do
      seen = 0
      roller = NamedRoller.new(self)
      game_loop { seen = roller.drawn }
    end

    assert_equal 9, player[:seen]
  end

  def test_clamp_variable_holds_the_number_of_that_name
    player = play do
      hearts = 3
      seen = 0
      game_loop do
        clamp_variable! :hearts, 0, 2
        seen = hearts
      end
    end

    assert_equal 2, player[:seen]
  end

  def test_copy_variable_writes_the_number_of_that_name
    player = play do
      hearts = 3
      lives = 9
      seen = 0
      game_loop do
        copy_variable! :hearts, :lives
        seen = hearts
      end
    end

    assert_equal 9, player[:seen]
  end

  def test_a_name_a_var_line_declares_means_that_variable_and_not_the_local
    player = play do
      var :left, 100
      left = 5
      seen = 0
      game_loop do
        draw_rect_at :left, 8, 4, 4, WHITE
        seen = left
        left += 0 if pressed(:a)
      end
    end

    assert_equal [WHITE, BLACK], [player.screen.pixel(101, 9), player.screen.pixel(6, 9)]
    assert_equal 5, player[:seen]
  end

  # A roll asks for a variable by a name that starts "__", which is VBlank's own: a local of the
  # game block with that name is not that variable.
  def test_a_local_spelled_like_a_variable_of_vblank_s_keeps_its_number
    player = play do
      __rng = 7
      die = 0
      roll :die, 3..3
      seen = 0
      game_loop { seen = __rng + die }
    end

    assert_equal 10, player[:seen]
  end

  # A library's own Hash, keyed by a handle while the setting up runs, is no look-up of the game's.
  def test_a_hash_outside_the_games_files_may_be_keyed_by_a_number
    library = VBlank.root.join("lib", "vblank", "version.rb").to_s
    keyed = eval("->(value) { { value => 1 }.size }", nil, library, __LINE__) # rubocop:disable Security/Eval -- a file that is not the game's
    player = play do
      h = rand(9..9)
      sizes = keyed.call(h)
      seen = 0
      game_loop { seen = sizes + h }
    end

    assert_equal 10, player[:seen]
  end

  # A scene made after the setting up counted a number draws it as it is made.
  def test_a_scene_made_after_a_repeat_draws_the_number_counted
    shown = lambda do |counted|
      player = play do
        screen :tiled
        level = 3
        if counted
          level = 0
          repeat(3) { level += 1 }
        end
        room = scene NumberShower, level
        game_loop { room.update }
      end
      (0...24).flat_map { |y| (0...40).map { |x| player.screen.pixel(x, y) } }
    end

    assert_includes shown.call(true), WHITE
    assert_equal shown.call(false), shown.call(true), "the scene draws another number than the one counted"
  end

  def test_verbs_the_walk_refuses_are_refused
    assert_refused do
      game_loop do
        write_value :hearts, 9
      end
    end
    assert_refused do
      game_loop do
        write_increase :hearts, 1
      end
    end
    assert_refused do
      game_loop do
        write_decrease :hearts, 1
      end
    end
    assert_refused do
      game_loop do
        repeat_counting_in(2, :hearts) { wait_vblank }
      end
    end
  end

  # A game that rolls into no plain number of that name is built as it was.
  def test_a_name_no_plain_number_has_keeps_the_variable_of_that_name
    player = play do
      seen = 0
      game_loop do
        roll :spare, 9..9
        seen += 1
      end
    end

    assert_equal 9, player[:spare]
  end

  # --- a number read by its name ---

  # A verb handed the name of a number of the game reads that number, as it writes it.
  def test_a_number_read_by_its_name_is_the_number_of_that_name
    player = play do
      left = 40
      game_loop do
        clear_screen :black
        draw_rect_at :left, 20, 8, 8, :white
      end
    end

    assert_equal [WHITE, BLACK], [player.screen.pixel(40, 20), player.screen.pixel(0, 20)]
  end

  def test_a_number_read_by_its_name_follows_the_loop
    player = play do
      left = 40
      game_loop do
        clear_screen :black
        draw_rect_at :left, 20, 8, 8, :white
        left += 20
      end
    end

    assert_equal 1, [40, 60, 80].count { |x| player.screen.pixel(x, 20) == WHITE }
    assert_equal BLACK, player.screen.pixel(0, 20)
  end

  def test_a_local_of_the_pass_read_by_its_name
    player = play do
      game_loop do
        left = 60
        clear_screen :black
        draw_rect_at :left, 20, 8, 8, :white
      end
    end

    assert_equal WHITE, player.screen.pixel(60, 20)
  end

  def test_a_number_with_a_fraction_read_by_its_name_is_drawn_at_its_whole_part
    player = play do
      left = 40.5
      game_loop do
        clear_screen :black
        draw_rect_at :left, 20, 8, 8, :white
      end
    end

    assert_equal [WHITE, BLACK], [player.screen.pixel(40, 20), player.screen.pixel(39, 20)]
  end

  def test_a_number_read_by_its_name_in_a_method_of_the_game
    player = play do
      left = 40
      painter = NamedPainter.new(self)
      game_loop { painter.paint }
    end

    assert_equal WHITE, player.screen.pixel(40, 20)
  end

  # A local that holds a Symbol the game changes is refused read by its name, as read by itself.
  def test_a_symbol_the_game_changes_read_by_name_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      program do
        mode = :title
        game_loop do
          mode = :play if pressed(:a)
          draw_rect_at :mode, 20, 8, 8, :white
        end
      end
    end

    assert_match(/`draw_rect_at` is given a name the game picks/, error.message)
  end

  # --- a number of the setting up ---

  def test_a_verb_above_the_loop_reads_the_number_of_that_name
    player = play do
      left = 40
      draw_rect_at :left, 20, 8, 8, :white
      game_loop { wait_vblank }
    end

    assert_equal [WHITE, BLACK], [player.screen.pixel(40, 20), player.screen.pixel(0, 20)]
  end

  # Each verb handed a number the setting up counted shows what it shows handed the number.
  def test_draw_number_shows_the_number_the_setting_up_counted
    assert_counted_picture { |level, _| draw_number level, 4, 4, :white }
  end

  def test_fade_takes_the_amount_the_setting_up_counted
    assert_counted_picture do |level, _|
      fill_rect 0, 0, 40, 40, :white
      fade :black, level * 20
    end
  end

  def test_camera_moves_by_the_number_the_setting_up_counted
    assert_counted_picture do |level, _|
      fill_rect 100, 20, 8, 8, :white
      camera level * 10, 0
    end
  end

  def test_scroll_to_moves_by_the_number_the_setting_up_counted
    assert_counted_picture(screen: :tiled) do |level, test|
      image(:block, "#" => :white, "." => :black) { (["####...."] * 8).join("\n") }
      tiles :ground, "b" => :block
      ground = background :ground, tiles: :ground, map: ["b" * 32] * 32
      ground.scroll_to level, 0
    end
  end

  # A Symbol Ruby takes for no local, such as a note's name, is left as it is.
  def test_a_name_that_no_local_can_have_is_left_as_it_is
    player = play do
      seen = 0
      game_loop do
        roll :C3, 9..9
        seen += 1
      end
    end

    assert_equal 9, player[:C3]
  end

  # A routine called above the loop writes a number, so the build asks which place each variable
  # is. A local that starts as nil and holds a sprite later keeps no number, and has no variable.
  def test_a_routine_counts_above_the_loop_beside_a_local_that_holds_a_sprite_later
    player = play do
      image :spot, width: 8, height: 8, data: Array.new(64, :red)
      hero = nil
      func(:put_up) { hero = sprite :spot, at: [1, 2] }
      @count = 0
      func(:count) { @count += 1 }
      call :count
      seen = 0
      game_loop do
        call :put_up
        seen = @count
      end
    end

    assert_equal 1, player[:seen]
  end

  private def play(&game)
    player = game_player
    player.run(program(&game), frames: 3)
    player
  end

  # The game, its setting up handed the number it counted in a repeat, shows what it shows
  # handed the number written.
  private def assert_counted_picture(screen: :bitmap, &game)
    counted = picture(screen, counted: true, &game)

    # Compared as a whole, so a failure does not print every pixel.
    assert picture(screen, counted: false, &game) == counted, "the picture differs from the one the number gives"
    refute_equal [BLACK], counted.uniq
  end

  private def picture(kind, counted:, &game)
    test = self
    player = play do
      screen kind
      level = 3
      if counted
        level = 0
        repeat(3) { level += 1 }
      end
      instance_exec(level, test, &game)
      game_loop { wait_vblank }
    end
    (0...160).step(2).flat_map { |y| (0...240).step(2).map { |x| player.screen.pixel(x, y) } }
  end

  private def program(&game)
    builder = VBlank::Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  private def assert_refused(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { program(&game) }
    assert_match(/cannot run on the console/, error.message)
  end

  private def public_verbs
    VBlank::RubyCompiler::Calls::VERB_MODULES.flat_map { |each| each.public_instance_methods(false) }.uniq -
      VBlank::RubyCompiler::Calls::COMPILER_METHODS
  end

  # Does +verb+, given the probe's name among its arguments, record a statement that changes the
  # variable of that name? Each place it takes an argument in is tried with each of PROBE_ARGUMENTS.
  private def writes_name_given?(verb)
    return false unless VBlank::Builder.method_defined?(verb)

    parameters = VBlank::Builder.instance_method(verb).parameters
    fewest = parameters.count { |kind, _| kind == :req }
    most = [fewest + parameters.count { |kind, _| kind == :opt }, 3].min
    (fewest..most).any? do |count|
      PROBE_ARGUMENTS.repeated_permutation(count).any? { |given| given.include?(PROBE) && records_write?(verb, given) }
    end
  end

  private def records_write?(verb, given)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    block = (proc {} if VBlank::Builder.instance_method(verb).parameters.any? { |kind, _| kind == :block })
    begin
      builder.public_send(verb, *given, &block) # rubocop:disable VBlank/ReachAround -- each verb is asked by name
    rescue LocalJumpError
      return false if block

      block = proc {} # a verb that yields, with no block parameter
      retry
    rescue StandardError
      return false # these arguments are not what the verb takes
    end
    builder.program.walk.any? do |node|
      operand = VBlank::IR::Unchanging::VARIABLE_WRITERS[node.kind]
      operand && node.operand_named(operand) == PROBE
    end
  end
end

# A part whose method rolls into a local of its own.
class NamedRoller
  def initialize(game) = @game = game

  def drawn
    hearts = 3
    @game.roll(:hearts, 9..9)
    hearts
  end
end

# A scene that draws a number it is handed, as it is made.
class NumberShower < VBlank::Scene
  def initialize(number) = draw_number(number, 4, 4, :white)

  def update = nil
end

# A part that draws where a number of the game says, which it names.
class NamedPainter
  def initialize(game) = @game = game

  def paint
    @game.clear_screen(:black)
    @game.draw_rect_at(:left, 20, 8, 8, :white)
  end
end
