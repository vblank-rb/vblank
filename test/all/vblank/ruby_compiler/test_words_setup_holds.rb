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
      MOVED = %%w[ONE TWO]
      ALWAYS = true
      Head = Struct.new(:title) do
        def big = self.title = "BIG"
      end
      HEAD = Head.new("ONE")

      def self.more(list) = list << "SIX"
      def self.loud(words) = words << "!"
      def self.name_it(row) = row.title = "BIG"

      # A part whose field one of its methods sets.
      class Grown
        def grow = @big = true
        def show(game) = game.draw_text(@big ? "BIG" : "ONE", 8, 8, :white)
      end

      class Written
        def initialize(game, clock) = game.draw_text("T #{clock.tick}", 8, 8, :white)
      end

      # Parts that build the words they draw, and one that changes them under a test.
      class Built
        def initialize(game)
          @words = +"ON"
          @words << "E"
          game.draw_text(@words, 8, 8, :white)
        end
      end

      class Trimmed
        def initialize(game, clock)
          @words = +"ONE"
          @words.clear if clock.tick > 3
          game.draw_text(@words, 8, 8, :white)
        end
      end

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

  # Lines that change a list under a test by +change+, and draw each word of it.
  def self.changed_list(change) = ["names = %w[ONE TWO]", "#{change} if clock.tick > 3", "names.each { |w| draw_text w, 8, 8, :white }"]

  # Lines that put +put+ into a list after +before+, and draw each thing of it by +shown+.
  def self.listed(*before, put, shown: "r") = [*before, "rows = []", put, "rows.each { |r| draw_text #{shown}, 8, 8, :white }"]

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
    "a Struct's field" => ['r = Row.new("ONE")', "draw_text r.title, #{SHOW}"],
    **%w[pop shift clear].to_h { |name| ["a list changed by #{name} under a test", changed_list("names.#{name}")] },
    **['append("SIX")', 'delete("ONE")', "delete_at(0)", 'fill("SIX")', 'keep_if { |w| w == "ONE" }',
       'delete_if { |w| w == "ONE" }'].to_h { |call| ["a list changed by #{call} under a test", changed_list("names.#{call}")] },
    "a constant popped under a test" => ["MOVED.pop if clock.tick > 3", "MOVED.each { |w| draw_text w, #{SHOW} }"],
    "a list given words from a changing number" => ["names = %w[ONE TWO]", 'names << "T #{clock.tick}"',
                                                    "names.each { |w| draw_text w, #{SHOW} }"],
    "a list changed past a way out" => ["names = %w[ONE TWO]", "[1].each do", "  next if clock.tick > 3", "  names.pop", "end",
                                        "names.each { |w| draw_text w, #{SHOW} }"],
    "a block's row given words from a changing number" => ['[%w[ONE]].each { |row| row << "T #{clock.tick}"; ' \
                                                          "row.each { |w| draw_text w, #{SHOW} } }"],
    "a list changed by a lambda" => ["names = %w[ONE TWO]", "trim = -> { names.pop }", "trim.call if clock.tick > 3",
                                     "names.each { |w| draw_text w, #{SHOW} }"],
    "words a part changes under a test" => ["%<module_name>s::Trimmed.new(game, clock)"],
    "a part made on either side of a test" => ["if clock.tick > 3", '  %<module_name>s::Shower.new(game, "BIG")', "else",
                                               '  %<module_name>s::Shower.new(game, "ONE")', "end"],
    "a part picked by a ternary" => ['clock.tick > 3 ? %<module_name>s::Shower.new(game, "BIG") : %<module_name>s::Shower.new(game, "ONE")'],
    "words put in through a local" => listed('line = "T #{clock.tick}"', "rows << line"),
    "words put in through a local of a local" => listed('line = "T #{clock.tick}"', "w = line", "rows << w"),
    "words put in through an instance variable" => listed('@w = "T #{clock.tick}"', "rows << @w"),
    "a number in a local put into words" => listed("hp = clock.tick", 'rows << "T #{hp}"'),
    "a number put into words as it is put in" => listed('rows << "T #{clock.tick}"'),
    "words in an Array put in, walked two deep" => ['line = "T #{clock.tick}"', "rows = []", "rows << [line]",
                                                    "rows.each { |r| r.each { |w| draw_text w, #{SHOW} } }"],
    "words made by map! from a changing number" => ['line = "T #{clock.tick}"', "names = %w[ONE]", "names.map! { line }",
                                                    "names.each { |w| draw_text w, #{SHOW} }"],
    "a list added to under a test held in an instance variable" => ["@big = clock.tick > 3", "names = %w[ONE]", 'names << "SIX" if @big',
                                                                    "names.each { |w| draw_text w, #{SHOW} }"],
    "a list added to under a test a local was set under" => ["big = false", "big = true if clock.tick > 3", "names = %w[ONE]",
                                                             'names << "SIX" if big', "names.each { |w| draw_text w, #{SHOW} }"],
    "a list added to under a test set with others" => ["big, _rest = clock.tick > 3, 0", "names = %w[ONE]", 'names << "SIX" if big',
                                                       "names.each { |w| draw_text w, #{SHOW} }"],
    "words put in by a block" => listed('line = "T #{clock.tick}"', "1.times { rows << line }"),
    "words put in by a block from its name" => listed('%w[A].each { |a| rows << "#{a}#{clock.tick}" }'),
    "words put in by index" => listed('line = "T #{clock.tick}"', "rows[0] = line"),
    "words put in by push" => listed('line = "T #{clock.tick}"', 'rows.push("ONE", line)'),
    "words put in by concat" => listed('line = "T #{clock.tick}"', "rows.concat([line])"),
    "a number's to_s added to words" => ["n = clock.tick.to_s", 'w = +"T"', "w << n", "draw_text w, #{SHOW}"],
    "words replaced by a number's to_s" => ["n = clock.tick.to_s", 'w = +"T"', "w.replace(n)", "draw_text w, #{SHOW}"],
    "a list added to under a test held in a local" => ["big = clock.tick > 3", "names = %w[ONE TWO]",
                                                   'names << "SIX" if big', "names.each { |w| draw_text w, #{SHOW} }"],
    "a list added to under a test of what a local was set from" => ["n = clock.tick", "big = n > 3", "names = %w[ONE TWO]",
                                                                'names << "SIX" if big', "names.each { |w| draw_text w, #{SHOW} }"]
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
    "a part's field handed words written out" => ["ONE", '%<module_name>s::Field.new(game, "ONE")'],
    "a list asked about and walked" => ["ONE", "names = %w[ONE]", "count = names.size", "names.each { |w| draw_text w, #{SHOW} }"],
    "a copy added to" => ["ONE", 'w = "ONE"', "v = w.dup", 'v << "!"', "draw_text w, #{SHOW}"],
    "a constant under another name" => ["ONE", "here = TITLE", "draw_text here, #{SHOW}"],
    "a part made in a loop" => ["ONE", '2.times { %<module_name>s::Shower.new(game, "ONE") }'],
    "a part made under a test of a constant" => ["ONE", "if ALWAYS", '  %<module_name>s::Shower.new(game, "ONE")', "end"],
    "a field its method sets, called each time" => ["BIG", "grown = %<module_name>s::Grown.new", "grown.grow", "grown.show(game)"],
    "a block over the rows of a block" => ["ONE", "[%w[ONE]].each { |row| row.each { |w| draw_text w, #{SHOW} } }"],
    "a block over a local of a block" => ["ONE", "1.times { row = %w[ONE]; row.each { |w| draw_text w, #{SHOW} } }",
                                          "1.times { row = [1]; row << 2 }"],
    "a list built with <<" => ["ONE", "names = []", 'names << "ONE"', "names.each { |w| draw_text w, #{SHOW} }"],
    "a list pushed to in a loop" => ["ONE", "names = []", '%w[ONE].each { |w| names.push(w) }', "names.each { |w| draw_text w, #{SHOW} }"],
    "a list changed by map!" => ["ONE", "names = %w[one]", "names.map!(&:upcase)", "names.each { |w| draw_text w, #{SHOW} }"],
    "words changed where they are" => ["ONE", 'w = +"one"', "w.upcase!", "draw_text w, #{SHOW}"],
    "a list changed under a test of a constant" => ["ONE", "names = %w[ONE]", "names << \"SIX\" unless ALWAYS",
                                                    "names.each { |w| draw_text w, #{SHOW} }"],
    "a list changed under a test of its index" => ["ONE", "names = %w[ONE]", '2.times { |i| names << "SIX" if i == 5 }',
                                                   "names.each { |w| draw_text w, #{SHOW} }"],
    "a list changed under a test of a setting" => ["ONE", "hard = setting(:hard, false)", "names = %w[ONE]", 'names << "SIX" if hard',
                                                   "names.each { |w| draw_text w, #{SHOW} }"],
    "words a part builds" => ["ONE", "%<module_name>s::Built.new(game)"],
    "a part made under a test of a setting" => ["ONE", "hard = setting(:hard, false)", "unless hard",
                                                '  %<module_name>s::Shower.new(game, "ONE")', "end"],
    "a part made under a test of the machine's own" => ["ONE", '%<module_name>s::Shower.new(game, "ONE") unless ENV["VBLANK_NOT_SET"]'],
    "a part made under a test of a constant's list" => ["ONE", '%<module_name>s::Shower.new(game, "ONE") if WORDS.any?'],
    "fixed words put in through a local" => ["ONE", *listed('line = "ONE"', "rows << line")],
    "a fixed number in a local put into words" => ["T 3", *listed("n = 3", 'rows << "T #{n}"')],
    "fixed words in an Array put in" => ["ONE", "rows = []", 'rows << ["ONE"]', "rows.each { |r| r.each { |w| draw_text w, #{SHOW} } }"],
    "fixed words made by map!" => ["TWO", 'line = "TWO"', "names = %w[ONE]", "names.map! { line }", "names.each { |w| draw_text w, #{SHOW} }"],
    "words put in by a block from its name" => ["ONE", *listed('%w[ONE].each { |a| rows << "#{a}" }')],
    "words put in by a block from its index" => ["P0", *listed('1.times { |i| rows << "P#{i}" }')],
    "words added under a test held in a local" => ["ONE", "hard = setting(:hard, false)", "quiet = !hard", "names = %w[ONE]",
                                                   'names << "SIX" unless quiet', "names.each { |w| draw_text w, #{SHOW} }"],
    "words added under a test set with others" => ["ONE", "no, _rest = false, 1", "names = %w[ONE]", 'names << "SIX" if no',
                                                   "names.each { |w| draw_text w, #{SHOW} }"]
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
    "a default handed on by super" => ["ONE", 'class Title < Base; def initialize(words = "ONE") = super(words); end', ""],
    "super under a test of a constant" => ["ONE",
                                           "class Title < Base\ndef initialize\nif NAME\nsuper(\"ONE\")\nelse\n" \
                                           "super(\"TWO\")\nend\nend\nend", ""]
  }.freeze

  UP_REFUSED = {
    "super on either side of a test" => [
      "class Title < Base\ndef initialize(clock)\nif clock.tick > 3\nsuper(\"BIG\")\nelse\nsuper(\"ONE\")\nend\nend\nend",
      ", clock"
    ],
    "super past a way out" => [
      "class Title < Base\ndef initialize(clock)\nreturn super(\"BIG\") if clock.tick > 3\nsuper(\"ONE\")\nend\nend", ", clock"
    ],
    "a scene line under a test" => ["class Title < Base\nend", ", \"ONE\"\n        title = scene(Title, \"BIG\") if clock.tick > 3"],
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

  def test_the_refusal_of_words_changed_on_a_later_line_calls_them_words
    error = assert_raises(VBlank::BuildError) do
      built_program(&case_game(:BLOCK_GAME, ['title = +"abc"', "draw_text title, #{SHOW}", "title.upcase!"]))
    end

    assert_match(/words that setup changes on a later line.*change the words before this line/m, error.message)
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
      built_program(&case_game(:SCENE_GAME, ["%<module_name>s::Written.new(game, clock)"]))
    end

    assert_match(/as a line of `initialize` itself, with no `g\.` in front of it/, error.message)
  end

  # A constant's list built up in setup shows the words it holds where they are drawn.
  def test_a_constant_added_to_in_setup_shows_what_it_holds
    module_name = next_module_name
    game = load_case(module_name, <<~RUBY).const_get(:GAME)
      module #{module_name}
        NAMES = []
        NAMES << "ONE"
        GAME = proc do
          screen :tiled
          NAMES.push("TWO")
          NAMES.each_with_index { |w, i| draw_text w, 8, 8 + (i * 10), :white }
          game_loop do
          end
        end
      end
    RUBY

    assert_shows "a constant added to", "ONE", game
  end

  # Words held by a name are not proved by moving the line, so the refusal says what is wrong.
  def test_the_refusal_of_words_a_part_holds_says_to_write_them_out
    GAMES.each do |game|
      error = assert_raises(VBlank::BuildError) do
        built_program(&case_game(game, ["%<module_name>s::Made.new(game, clock)"]))
      end

      assert_match(/The words can hold a number that the game changes.*write the words out as one String/m, error.message)
    end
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
