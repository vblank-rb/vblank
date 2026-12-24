# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# `draw_text` in setup shows words only where they are proved fixed: written out, or held by a name
# that setup sets once from words written out. Every other form is refused, in the game block and in
# a scene class's `initialize`, since setup makes its words once and a number in them would show as
# it was.
class TestWordsSetupHolds < Minitest::Test
  include RubyAnswers

  # Each game is a file of its own, loaded by the test.
  runs_on_the_main_ractor!

  # The file of one case: its classes and constants, a scene class that runs the lines in its
  # `initialize`, and a game block that runs them itself.
  CASE_FILE = <<~'RUBY'
    module %<module_name>s
      Clock = Struct.new(:tick)
      Row = Struct.new(:title)
      TITLE = "ONE"
      WORDS = %%w[ONE TWO].freeze
      CUT = Row.new("ONE")
      ROWS = { gba: CUT }.freeze

      class Player
        def initialize(clock) = @clock = clock
        def label = "T #{@clock.tick}"
      end

      class Shower
        def initialize(game, words) = game.draw_text(words, 8, 8, :white)
      end

      def self.label(game, words) = game.draw_text(words, 8, 8, :white)

      # Parts that draw a field of their own, one handed it and one making it.
      class Field
        def initialize(game, words)
          @words = words
          game.draw_text @words, 8, 8, :white
        end
      end

      class Made
        def initialize(game, clock)
          @words = "T #{clock.tick}"
          game.draw_text @words, 8, 8, :white
        end
      end

      module Prep
        def prep(clock) = @helped = "T #{clock.tick}"
      end

      class Shown < VBlank::Scene
        include Prep

        def initialize(game, clock, %<params>s)
          %<lines>s
        end

        def update = nil
      end

      made_above = "T #{Clock.new(0).tick}"
      written_above = "ONE"

      BLOCK_GAME = proc do
        screen :tiled
        extend Prep
        game = self
        clock = Clock.new(0)
        %<lines>s
        game_loop { clock.tick += 1 }
      end

      SCENE_GAME = proc do
        screen :tiled
        clock = Clock.new(0)
        %<above>s
        title = scene Shown, self, clock%<given>s
        game_loop do
          clock.tick += 1
          title.update
        end
      end
    end
  RUBY

  SHOW = "8, 8, :white"
  GAMES = %i[BLOCK_GAME SCENE_GAME].freeze

  # Lines of setup that make words from a number the game changes, or that are not proved.
  REFUSED = {
    "a local" => ['w = "T #{clock.tick}"', "draw_text w, #{SHOW}"],
    "an instance variable" => ['@w = "T #{clock.tick}"', "draw_text @w, #{SHOW}"],
    "an Array" => ['a = ["T #{clock.tick}"]', "draw_text a[0], #{SHOW}"],
    "a Hash" => ['h = { k: "T #{clock.tick}" }', "draw_text h[:k], #{SHOW}"],
    "a Struct" => ['r = Row.new("T #{clock.tick}")', "draw_text r.title, #{SHOW}"],
    "a Struct in an instance variable" => ['@r = Row.new("T #{clock.tick}")', "draw_text @r.title, #{SHOW}"],
    "+" => ['w = "T " + clock.tick.to_s', "draw_text w, #{SHOW}"],
    "format" => ['w = format("T %d", clock.tick)', "draw_text w, #{SHOW}"],
    "format on the line" => ["draw_text format(\"T %d\", clock.tick), #{SHOW}"],
    "a ternary" => ['w = clock.tick > 0 ? "A" : "B"', "draw_text w, #{SHOW}"],
    "an Array item" => ["w = %w[A B C][clock.tick]", "draw_text w, #{SHOW}"],
    "a method" => ["player = Player.new(clock)", "w = player.label", "draw_text w, #{SHOW}"],
    "a class handed it" => ['Shower.new(game, "T #{clock.tick}")'],
    "a module's helper handed it" => ['w = "T #{clock.tick}"', "%<module_name>s.label(game, w)"],
    "a lambda handed it" => ["show = ->(words) { draw_text words, #{SHOW} }", 'show.call("T #{clock.tick}")'],
    "a lambda that reads it" => ['w = "T #{clock.tick}"', "show = -> { draw_text w, #{SHOW} }", "show.call"],
    "a part" => ['w = "T #{clock.tick}"', "part(:play) { draw_text w, #{SHOW} }"],
    "an item picked by a changing number" => ["names = %w[A B]", "draw_text names[clock.tick], #{SHOW}"],
    "a local put into an interpolation" => ['w = "T #{clock.tick}"', "draw_text \"X \#{w}\", #{SHOW}"],
    "an instance variable put into an interpolation" => ['@w = "T #{clock.tick}"', "draw_text \"\#{@w}\", #{SHOW}"],
    "a local added to" => ['w = +"T"', "w << clock.tick.to_s", "draw_text w, #{SHOW}"],
    "a local added to under another name" => ['w = +"A"', "v = w", "v << clock.tick.to_s", "draw_text w, #{SHOW}"],
    "a local set in a block" => ['w = "A"', '1.times { w = "T #{clock.tick}" }', "draw_text w, #{SHOW}"],
    "a Struct changed under another name" => ['r = Row.new("ONE")', "s = r", 's.title = "T #{clock.tick}"', "draw_text r.title, #{SHOW}"],
    "a constant changed under another name" => ["c = CUT", 'c.title = "T #{clock.tick}"', "draw_text CUT.title, #{SHOW}"],
    "a block over an Array written out" => ['["T #{clock.tick}"].each { |w| draw_text w, ' + SHOW + " }"],
    "a block over an Array in a local" => ['names = ["T #{clock.tick}"]', "names.each { |w| draw_text w, #{SHOW} }"],
    "a block over an instance variable" => ['@names = ["T #{clock.tick}"]', "@names.each { |w| draw_text w, #{SHOW} }"],
    "a block over an Array added to" => ['names = ["A"]', 'names << "T #{clock.tick}"', "names.each { |w| draw_text w, #{SHOW} }"],
    "a block over an Array set under another name" => ['names = ["A"]', "other = names", 'other[0] = "T #{clock.tick}"',
                                                      "names.each_with_index { |w, i| draw_text w, #{SHOW} }"],
    "a block local made from a changing number" => ['2.times { |i| w = "T #{clock.tick}"; draw_text w, ' + SHOW + " }"],
    "a block local set from words made outside" => ['base = "T #{clock.tick}"', "%w[A].each { |a| w = base; draw_text w, #{SHOW} }"],
    "a block local added to" => ['%w[A].each { |a| w = +"T"; w << clock.tick.to_s; draw_text w, ' + SHOW + " }"],
    "a local set again under a test" => ['w = "SML"', 'w = "BIG" if clock.tick > 3', "draw_text w, #{SHOW}"],
    "an instance variable set again under a test" => ['@w = "SML"', '@w = "BIG" if clock.tick > 3', "draw_text @w, #{SHOW}"],
    "an instance variable set again under unless" => ['@w = "SML"', '@w = "BIG" unless clock.tick < 3', "draw_text @w, #{SHOW}"],
    "an instance variable set on either side of a test" => ["if clock.tick > 3", '  @w = "BIG"', "else", '  @w = "SML"', "end",
                                                            "draw_text @w, #{SHOW}"],
    "a local set by a case" => ["case clock.tick", 'when 0 then w = "ONE"', 'else w = "TWO"', "end", "draw_text w, #{SHOW}"],
    "a list set again under a test" => ["names = %w[EF]", "names = %w[AB] if clock.tick > 3", "names.each { |w| draw_text w, #{SHOW} }"],
    "a list in an instance variable set again under a test" => ["@names = %w[EF]", "@names = %w[AB] if clock.tick > 3",
                                                               "@names.each { |w| draw_text w, #{SHOW} }"],
    "a helper that sets it" => ['@helped = "ONE"', "prep(clock)", "draw_text @helped, #{SHOW}"],
    "a flag set from a changing number" => ["big = clock.tick > 3", 'w = big ? "BIG" : "SML"', "draw_text w, #{SHOW}"],
    "a ternary on a flag on the line" => ["big = clock.tick > 3", "draw_text(big ? \"BIG\" : \"SML\", #{SHOW})"],
    "a part's field made from a changing number" => ["%<module_name>s::Made.new(game, clock)"],
    "a part's field handed words from a changing number" => ['%<module_name>s::Field.new(game, "T #{clock.tick}")'],
    "a local set under another name and changed under a test" => ['w = "abc"', "v = w", "v.upcase! if clock.tick > 3",
                                                                  "draw_text w, #{SHOW}"],
    "a Struct's field" => ['r = Row.new("ONE")', "draw_text r.title, #{SHOW}"]
  }.freeze

  # Lines of setup that show words proved fixed, each with the words they show.
  SHOWN = {
    "a local" => ["ONE", 'w = "ONE"', "draw_text w, #{SHOW}"],
    "an instance variable" => ["ONE", '@w = "ONE"', "draw_text @w, #{SHOW}"],
    "a constant" => ["ONE", "draw_text TITLE, #{SHOW}"],
    "a field of a constant's row" => ["ONE", "draw_text CUT.title, #{SHOW}"],
    "a row picked from a constant" => ["ONE", "here = ROWS.fetch(:gba)", "draw_text here.title, #{SHOW}"],
    "a fixed ternary" => ["ONE", "big = true", 'w = big ? "ONE" : "TWO"', "draw_text w, #{SHOW}"],
    "a block over an Array written out" => ["ONE", "%w[ONE].each { |w| draw_text w, #{SHOW} }"],
    "a block over an Array in a local" => ["ONE", "names = %w[ONE]", "names.each { |w| draw_text w, #{SHOW} }"],
    "a part" => ["ONE", 'w = "ONE"', "part(:play) { draw_text w, #{SHOW} }"],
    "a block local made from its index" => ["P0", 'Array.new(1) { |i| w = "P#{i}"; draw_text w, ' + SHOW + " }"],
    "a local put into an interpolation" => ["S ONE", 'w = "ONE"', "draw_text \"S \#{w}\", #{SHOW}"],
    "a number put into an interpolation" => ["S 1", "n = 1", "draw_text \"S \#{n}\", #{SHOW}"],
    "a flag written out" => ["ONE", "big = 2 > 1", 'w = big ? "ONE" : "TWO"', "draw_text w, #{SHOW}"],
    "a ternary on the line" => ["ONE", "big = true", "draw_text(big ? \"ONE\" : \"TWO\", #{SHOW})"],
    "a copy of a fixed local" => ["ONE", 'n = "ONE"', "@w = n", "draw_text @w, #{SHOW}"],
    "a part's field handed words written out" => ["ONE", '%<module_name>s::Field.new(game, "ONE")']
  }.freeze

  # A scene class that draws the words it is handed, and classes of each case that hand them up,
  # or keep them in a field. Each with what the `scene` line hands Title.
  UP_FILE = <<~'RUBY'
    module %<module_name>s
      Clock = Struct.new(:tick)
      NAME = "ONE"

      class Base < VBlank::Scene
        def initialize(words) = draw_text(words, 8, 8, :white)
        def update = nil
      end

      class Label < VBlank::Scene
        def initialize(clock, words = "SML") = draw_text(words, 8, 8, :white)
        def update = nil
      end

      %<classes>s

      GAME = proc do
        screen :tiled
        clock = Clock.new(0)
        title = scene Title%<given>s
        game_loop do
          clock.tick += 1
          title.update
        end
      end
    end
  RUBY

  # A Title that keeps the words handed to it in a field and draws the field.
  def self.keeping(params, shown = "@name")
    "class Title < VBlank::Scene\n" \
      "def initialize(#{params})\n@name = name\ndraw_text #{shown}, 8, 8, :white\nend\n" \
      "def update = nil\nend"
  end

  UP_SHOWN = {
    "a field kept from the scene line" => ["ONE", keeping("name"), ', "ONE"'],
    "a field kept by keyword" => ["ONE", keeping("name:"), ', name: "ONE"'],
    "a field put into words" => ["ONE WINS", keeping("name", '"#{@name} WINS"'), ', "ONE"'],
    "a field kept from the default" => ["ONE", keeping('name = "ONE"'), ""],
    "words written to super" => ["ONE", 'class Title < Base; def initialize = super("ONE"); end', ""],
    "a constant handed to super" => ["ONE", "class Title < Base\ndef initialize = super(NAME)\nend", ""],
    "a number beside words written to super" => ["ONE", 'class Title < Base; def initialize(clock) = super("ONE"); end', ", clock"],
    "a bare super" => ["ONE", "class Title < Base\ndef initialize(words)\nsuper\nend\nend", ', "ONE"'],
    "an inherited initialize" => ["ONE", "class Title < Base\nend", ', "ONE"'],
    "a default handed on by super" => ["ONE", 'class Title < Base; def initialize(words = "ONE") = super(words); end', ""]
  }.freeze

  UP_REFUSED = {
    "words made for super" => ['class Title < Base; def initialize(clock) = super("T #{clock.tick}"); end', ", clock"],
    "words made of two parameters" => ['class Title < Base; def initialize(name, clock) = super("#{name} #{clock.tick}"); end',
                                       ', "HP", clock'],
    "a parameter set again before super" => [
      'class Title < Base; def initialize(words, clock); words = "#{words} #{clock.tick}"; super(words); end; end', ', "HP", clock'
    ],
    "words made over a default" => ['class Title < Label; def initialize(clock) = super(clock, "T #{clock.tick}"); end', ", clock"],
    "a ternary handed to super" => ['class Title < Base; def initialize(clock) = super(clock.tick > 3 ? "BIG" : "SML"); end', ", clock"],
    "a field kept from words made on the scene line" => [keeping("name"), ', "T #{clock.tick}"']
  }.freeze

  # What the `scene` line hands `initialize`'s parameter, above it what it needs, and the parameter.
  HANDED_REFUSED = {
    "words made on the scene line" => ['', ', "T #{clock.tick}"', "given"],
    "words made above the scene line" => ['w = "T #{clock.tick}"', ", w", "given"],
    "words from a method" => ["player = Player.new(clock)", ", player.label", "given"]
  }.freeze

  HANDED_SHOWN = {
    "words written on the scene line" => ['', ', "ONE"', "given"],
    "a local of words written out" => ['w = "ONE"', ", w", "given"],
    "a parameter left at its default" => ['', "", 'given = "ONE"']
  }.freeze

  REFUSAL = /`draw_text` given (words that setup works out|words in a method that setup calls|a local of a block inside setup, where the words)/

  # A build reads its game's file, so each file stays until the test ends.
  def setup = @folder = Dir.mktmpdir

  def teardown = FileUtils.remove_entry(@folder)

  def test_words_not_proved_fixed_are_refused_in_the_game_block_and_in_a_scene_class
    REFUSED.each do |form, lines|
      GAMES.each do |game|
        assert_refused("#{form}, #{game}", case_game(game, lines))
      end
    end
  end

  def test_words_a_scene_line_hands_that_are_not_proved_fixed_are_refused
    HANDED_REFUSED.each do |form, (above, given, params)|
      assert_refused(form, case_game(:SCENE_GAME, ["draw_text given, #{SHOW}"], above: above, given: given, params: params))
    end
  end

  def test_words_proved_fixed_are_shown_in_the_game_block_and_in_a_scene_class
    SHOWN.each do |form, (words, *lines)|
      GAMES.each do |game|
        assert_shows("#{form}, #{game}", words, case_game(game, lines))
      end
    end
  end

  def test_words_a_scene_line_hands_that_are_proved_fixed_are_shown
    HANDED_SHOWN.each do |form, (above, given, params)|
      assert_shows(form, "ONE", case_game(:SCENE_GAME, ["draw_text given, #{SHOW}"], above: above, given: given, params: params))
    end
  end

  def test_words_a_scene_class_hands_up_or_keeps_in_a_field_are_shown_where_fixed
    UP_SHOWN.each do |form, (words, classes, given)|
      assert_shows(form, words, up_game(classes, given))
    end
  end

  def test_words_a_scene_class_hands_up_or_keeps_in_a_field_are_refused_where_not_fixed
    UP_REFUSED.each do |form, (classes, given)|
      assert_refused(form, up_game(classes, given))
    end
  end

  # Words made above the game block are made one time, from whatever the number was then.
  def test_words_made_above_the_game_block_are_refused
    assert_refused("words made above", case_game(:BLOCK_GAME, ["draw_text made_above, #{SHOW}"]))
    assert_shows("words written above", "ONE", case_game(:BLOCK_GAME, ["draw_text written_above, #{SHOW}"]))
  end

  def test_the_refusal_says_to_write_the_words_out_as_one_string
    error = assert_raises(VBlank::BuildError) do
      built_program(&case_game(:BLOCK_GAME, ["draw_text WORDS[0], #{SHOW}"]))
    end

    assert_match(/write the words out as one String/, error.message)
  end

  def test_the_refusal_of_words_of_a_block_says_one_line_for_each_string
    error = assert_raises(VBlank::BuildError) do
      built_program(&case_game(:BLOCK_GAME, ['names = ["T #{clock.tick}"]', "names.each { |w| draw_text w, #{SHOW} }"]))
    end

    assert_match(/write one `draw_text` line for each String/, error.message)
  end

  def test_the_refusal_in_a_method_of_a_scene_class_says_no_game_before_draw_text
    error = assert_raises(VBlank::BuildError) do
      built_program(&case_game(:SCENE_GAME, ["%<module_name>s::Made.new(game, clock)"]))
    end

    assert_match(/as a line of `initialize` itself, with no `g\.` in front of it/, error.message)
  end

  private def assert_refused(name, game)
    error = assert_raises(VBlank::BuildError, "#{name}: must be refused") { built_program(&game) }

    assert_match REFUSAL, error.message, name
  end

  private def assert_shows(name, words, game)
    written = case_game(:BLOCK_GAME, ["draw_text #{words.inspect}, #{SHOW}"])
    assert_equal words_area(&written), words_area(&game), name
  rescue VBlank::RubyCompiler::Refused => e
    flunk "#{name}: #{e.message}"
  end

  # What the words' part of the screen holds once a few passes have run.
  private def words_area(&game)
    player = game_player.run(built_program(&game), frames: 4)
    Array.new(8) { |row| Array.new(48) { |column| player.screen.pixel(8 + column, 8 + row) } }
  end

  private def case_game(game, lines, above: "", given: ", nil", params: "given")
    module_name = next_module_name
    lines = lines.map { |line| line.gsub("%<module_name>s", module_name) }.join("\n      ")
    load_case(module_name, format(CASE_FILE, module_name: module_name, lines: lines, above: above, given: given, params: params))
      .const_get(game)
  end

  private def up_game(classes, given)
    module_name = next_module_name
    load_case(module_name, format(UP_FILE, module_name: module_name, classes: classes, given: given)).const_get(:GAME)
  end

  private def next_module_name = "WordsSetupHolds#{@cases = (@cases || 0) + 1}_#{name}"

  private def load_case(module_name, source)
    file = File.join(@folder, "#{module_name}.rb")
    File.write(file, source)
    load file
    Object.const_get(module_name)
  end
end
