# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a program's own settings ask of a console (Console::Questions#program_question), asked of
# every console's build at once, as test_refused_verbs.rb asks each refused verb.
class TestQuestions < Minitest::Test
  # Every console's build but the Genesis's writes the main volume to its sound chip
  # (test/main_volume_tests.rb), DOS's by lowering every voice's level. The Genesis's chips have none,
  # so its build refuses a game that names one, rather than play it at another loudness.
  def test_a_main_volume_is_refused_by_a_console_without_one
    consoles = VBlank::Console.kits.map(&:name).reject { |console| VBlank::Console.described(console).sets_main_volume }
    assert_equal %i[genesis], consoles

    printed = StringIO.new
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("MAINVOL", console: :genesis, sound: { main_volume: 96 }, out: StringIO.new, err: printed) do
        game_loop { nil }
      end
    end
    assert_match(/main volume/, "#{printed.string} #{error.message}")
    assert_equal consoles, consoles_whose_table_says_no { |answers| answers.part_answer(:"sound:", :main_volume).shown == :no }
  end

  # `saves_keep_everything` changes nothing a player sees, so no case of it can be written
  # (answer_cases.rb). It checks what the records keep, so it is made wherever a record is: each
  # console's build is asked here, and its table with it.
  def test_saves_keep_everything_is_made_wherever_a_record_is
    refused = VBlank::Console.kits.map(&:name).reject do |console|
      VBlank.build("KEEP", consoles: [console], console: console, out: StringIO.new, err: StringIO.new) do
        hearts = 3
        file = save_data(:file) { keep hearts }
        saves_keep_everything
        game_loop do
          hearts += 1
          file[0].save if pressed(:a)
        end
      end
    rescue VBlank::BuildError
      false
    end

    %i[save_data saves_keep_everything].each do |verb|
      assert_equal refused, consoles_whose_table_says_no { |answers| answers.answer(verb).refused? }, verb
    end
  end

  # DOS is a name of its own and takes no "a".
  def test_a_refusal_names_dos_without_an_article
    printed = StringIO.new
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("SHAKE", consoles: %i[dos], console: :dos, out: StringIO.new, err: printed) do
        game_loop { rumble frames: 4 }
      end
    end

    said = "#{printed.string} #{error.message}"
    assert_match(/\. On DOS, /, said)
    refute_match(/\ba DOS,/, said)
  end

  # A set painted from an Array is refused whole where it is, whether or not the game ever
  # repaints it, so the words name what was written and no repainting.
  def test_tiles_painted_from_an_array_and_never_repainted_are_refused_for_what_they_are
    printed = StringIO.new
    assert_raises(VBlank::BuildError) do
      VBlank.build("STILL", consoles: %i[ps1], console: :ps1, out: StringIO.new, err: printed) do
        screen :tiled, backdrop: :blue
        colors :ink, %i[transparent white red]
        tag = tiles :tag, from: Array.new(32, 0x22, width: :byte), count: 1, colors: :ink
        background :front, tiles: :tag, map: [[1]]
        game_loop {}
      end
    end

    assert_match(/`tiles from:` an Array/, printed.string)
    refute_match(/as it runs|while it runs|changed/, printed.string)
  end

  # That a cell waits for the next frame is the console's way, not something its build has yet to
  # make, whether or not the build makes the bar: so the words say "cannot", and a computer's build,
  # which makes the bar, says it too.
  def test_a_bar_cell_written_now_is_told_what_the_console_cannot_do
    console = VBlank::Console.described(:genesis)
    [false, true].each do |leaves_unmade|
      refusals = VBlank::Console::Answers::Genesis.refusals(program_for(:genesis).walk, console, leaves_unmade: leaves_unmade)

      assert_match(/bar's cell .* and a Sega Genesis cannot: /, refusals.map(&:words).grep(/bar's cell/).join)
    end
  end

  # The parts a line can be refused for while its verb works, each with a game that asks for it.
  PARTS_ASKED = %i[
    turning_background turning_screen bigger_pixels given_up_rows see_through subtract changing_amount
    part_of_screen glides shaped_recording sprites_in_blocks missing_button more_controllers
  ].freeze

  # A line refused for one part of a verb that works is told about that part, not everything the
  # verb does.
  def test_a_refused_part_of_a_verb_that_works_is_never_told_the_verbs_whole_answer
    PARTS_ASKED.each do |part|
      refused_somewhere = VBlank::Console.kits.sum do |kit|
        program = part_program(kit.name, part_game(part))
        refusals = kit.answers.refusals(program.walk, VBlank::Console.described(kit.name))
        of_part = refusals.select { |refusal| refusal.part == part && !kit.answers.answer(refusal.verb).refused? }
        of_part.each do |refusal|
          refute_includes refusal.words, kit.answers.words_of(refusal.verb), "#{kit.title}: #{part}"
        end
        of_part.length
      end

      assert_operator refused_somewhere, :>, 0, "no console refused the game for #{part}"
    end
  end

  def test_a_turning_background_on_the_color_is_refused_shortly_saying_what_to_do
    words = VBlank::Console::Answers::Color
            .refusals(part_program(:gbc, part_game(:turning_background)).walk, VBlank::Console.described(:gbc))
            .select { |refusal| refusal.part == :turning_background }.map(&:words)

    assert_equal 1, words.length
    assert_match(/turns or resizes a background.*To fix this, take away `rotate!` and `scale`/, words.first)
    assert_operator words.first.length, :<, 300
  end

  private def part_program(console, game)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval(&game)
    b.finalize_program
    b.program
  end

  private def part_game(part)
    case part
    when :turning_background, :turning_screen
      proc do
        screen :rotozoom
        image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
        tiles :set, "#" => :wall
        room = background :room, tiles: :set, map: ["####", "####"]
        game_loop { room.rotate!(room.angle + 1) }
      end
    when :bigger_pixels
      proc do
        screen :bitmap, pixel_size: 2
        game_loop { nil }
      end
    when :given_up_rows
      proc do
        screen :bitmap, shown_rows: 16...96
        game_loop { nil }
      end
    when :see_through then see_through_game
    when :subtract then see_through_game(shows: 100, shows_behind: 100, subtract: true)
    when :changing_amount then changing_amount_game
    when :part_of_screen
      proc do
        game_loop { fade :black, 50, inside: [0, 0, 20, 20] }
      end
    when :glides then gliding_game
    when :shaped_recording
      proc do
        boom = sample :boom, pcm: [60, -60] * 400, rate: 8000, envelope: { release: 0.25 }
        game_loop { boom.play if pressed(:a) }
      end
    when :sprites_in_blocks
      proc do
        game_loop { pixelate 8 }
      end
    when :missing_button
      proc do
        game_loop { halt if held(:l) || held(:x) }
      end
    when :more_controllers
      proc do
        game_loop { halt if held(:a, player: 5) }
      end
    end
  end

  private def see_through_game(**amounts)
    amounts = { transparency: 50 } if amounts.empty?
    proc do
      screen :tiled
      image(:dot, "#" => :red) { Minitest::Test::SOLID_TILE }
      layers :back, :glass
      layer(:glass, **amounts) { sprite :dot, at: [0, 0] }
      game_loop { nil }
    end
  end

  private def changing_amount_game
    proc do
      screen :tiled
      image(:dot, "#" => :red) { Minitest::Test::SOLID_TILE }
      layers :back, :glass
      mist = 50
      layer(:glass, transparency: mist) { sprite :dot, at: [0, 0] }
      game_loop { mist += 1 }
    end
  end

  private def gliding_game
    proc do
      instrument :tone, pcm: [60, -60] * 400, rate: 8000, note: :C4
      notes = [VBlank::Audio::Score::Note.new(at: 0, key: :C4), VBlank::Audio::Score::Note.new(at: 24, key: :C5, glides: true)]
      music = songs :music, [VBlank::Audio::Score.new(parts: [VBlank::Audio::Score::Part.new(plays: :tone, notes: notes)])]
      music.play 0
      game_loop { nil }
    end
  end

  private def consoles_whose_table_says_no
    VBlank::Console.kits.select { |kit| yield(kit.answers) }.map(&:name)
  end

  # A cell written now is refused by a console whose video memory is written only between frames. A
  # plain background's refusal is in words about that background and the reason; only a status
  # bar's is about a bar.
  def test_a_background_cell_written_now_is_refused_in_words_about_the_background
    { snes: VBlank::Console::Answers::SNES, genesis: VBlank::Console::Answers::Genesis }.each do |console, answers|
      refusals = answers.refusals(program_for(console).walk, VBlank::Console.described(console)).map(&:words)
      background = refusals.find { |words| words.include?("background :room") }

      assert background, "#{console} refuses the background's cell: #{refusals.inspect}"
      assert_match(/between frames/, background)
      assert_match(/frame being drawn/, background)
      refute_match(/bar/, background)
    end
  end

  def test_a_status_bar_cell_written_now_is_still_refused_in_words_about_the_bar
    { snes: VBlank::Console::Answers::SNES, genesis: VBlank::Console::Answers::Genesis }.each do |console, answers|
      refusals = answers.refusals(program_for(console).walk, VBlank::Console.described(console)).map(&:words)

      assert(refusals.any? { |words| words.include?("a bar's cell") }, "#{console} refuses the bar's cell: #{refusals.inspect}")
    end
  end

  # A cell in front covers every sprite on the Color, so a sprite told `in_front: true` has nothing
  # to go over, and is told why.
  def test_a_sprite_in_front_on_the_color_is_refused_saying_why
    words = sprite_in_front_refusal(:gbc, VBlank::Console::Answers::Color)

    assert_match(/in_front: true/, words)
    assert_match(/over every sprite/, words)
  end

  # A Super Nintendo sprite has a priority over marked cells, which its build does not set yet.
  def test_a_sprite_in_front_on_the_super_nintendo_is_refused_as_not_made_yet
    words = sprite_in_front_refusal(:snes, VBlank::Console::Answers::SNES)

    assert_match(/in_front: true/, words)
    assert_match(/does not make that yet/, words)
    refute_match(/over every sprite/, words)
  end

  private def sprite_in_front_refusal(console, answers)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      screen :tiled
      image(:dot, "#" => :red) { Minitest::Test::SOLID_TILE }
      sprite :dot, at: [0, 0], in_front: true
      game_loop { nil }
    end
    b.finalize_program

    answers.refusals(b.program.walk, VBlank::Console.described(console)).map(&:words).join(" ")
  end

  # Which background a cell written now is in, a bar or not, is looked up once for all the program's
  # cells, not once a cell: a game with twice the cells walks about twice the nodes, not four times.
  def test_the_nodes_walked_grow_with_the_cells_written_now_not_with_their_square
    few = nodes_walked_by_refusals(cells_written_now(8))
    many = nodes_walked_by_refusals(cells_written_now(16))

    assert_operator many, :<=, few * 2.5, "the refusals walked #{few} nodes for 8 cells and #{many} for 16"
  end

  # The nodes the Super Nintendo's refusals of +program+ visit: each a call of Node#walk_tree_afresh.
  private def nodes_walked_by_refusals(program)
    walked = 0
    trace = TracePoint.new(:call) { |point| walked += 1 if point.method_id == :walk_tree_afresh }
    trace.enable(target_thread: Thread.current) do
      VBlank::Console::Answers::SNES.refusals(program.walk, VBlank::Console.described(:snes))
    end
    walked
  end

  # A background :room with +count+ cells written now.
  private def cells_written_now(count)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    b.instance_eval do
      screen :tiled
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :set, "#" => :wall, "g" => :wall
      room = background :room, tiles: :set, map: ["#" * 16, "#" * 16]
      game_loop { count.times { |at| room.set_tile at, 1, "g", now: true } }
    end
    b.finalize_program
    b.program
  end

  # A background :room and a status bar, each with a cell written now.
  private def program_for(console)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      screen :tiled
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :set, "#" => :wall, "g" => :wall
      room = background :room, tiles: :set, map: ["####", "####"]
      bar = status_bar :score, tiles: :set, map: ["####"], top: screen_height - 8
      game_loop do
        room.set_tile 1, 1, "g", now: true
        bar.set_tile 1, 0, "g", now: true
      end
    end
    b.finalize_program
    b.program
  end
end
