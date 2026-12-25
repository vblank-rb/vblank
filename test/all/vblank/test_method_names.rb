# frozen_string_literal: true

require "test_helper"

# A method's name has to tell a reader what calling it does, without opening the body. That is a
# judgement no test can make, so this checks only the half of it a pattern can see: the shapes that
# kept turning up in names that told the reader nothing — articles and prose, a vague verb with no
# object, a two-letter abbreviation, a whole sentence, a "this" whose referent only the body says.
# See "Naming methods" in .claude/CLAUDE.md.
class TestMethodNames < Minitest::Test
  LIB = VBlank.root.join("lib").to_s

  # `the_`, `an_`, and a lone `a_` read as prose. "a frame" meaning "per frame" is a rate, not an
  # article, and the console's sound channel A is a name — those two are let through.
  ARTICLE = /(?:\A|_)(?:the|an)(?:_|\z)|(?:\A|_)a_(?!frame\z|config\z)/

  # A verb that says something happens without saying what.
  VAGUE_VERB = /\A(?:handle|process|do|deal_with|sort_out|settle|take_care_of)_/

  # "this" leaves a reader to open the code to learn which one is meant: a method, an instance
  # variable or a constant says what the thing is, with its unit.
  THIS = /(?:\A|_)this(?:_|\z)/i
  THIS_IN_CAMEL_CASE = /This(?=[A-Z0-9_]|\z)/

  # Seven words is a sentence, not a name. Six can still be a precise one — "emit divide by
  # power of two" says exactly what comes out — and the prose six-word names use articles.
  MOST_WORDS = 6

  # Two letters is an abbreviation unless it is one of these, which every reader already knows.
  # `bx` is the ARM instruction of that name, `lm` and `sm` the Super FX's (SNES::GSU), and `ok?`
  # is plain English.
  SHORT_NAMES = %w[x y w h id at of to io op ok bx lm sm].freeze

  # `d` and `a` are the 68000's data and address registers, as every listing of it spells them, and
  # `li`, `la`, `b`, `j` and `jr` are MIPS instructions, as every listing of the R3000 spells them, so
  # each is let through in its own encoder alone. Anywhere else one letter names nothing.
  ENCODER_NAMES = { "vblank/ir/backends/genesis/m68000.rb" => %w[d a],
                    "vblank/ir/backends/ps1/r3000.rb" => %w[li la b j jr] }.freeze

  private def defined_methods
    Dir.glob("#{LIB}/**/*.rb").flat_map do |path|
      File.foreach(path).with_index(1).filter_map do |line, number|
        name = line[/^\s*def (?:self\.)?([a-z_][a-zA-Z0-9_]*[?!=]?)/, 1]
        [name, "#{path.delete_prefix("#{LIB}/")}:#{number}"] if name
      end
    end
  end

  # Instance variables, and the constants a line defines, each with where it is. Comment lines
  # are prose and are left out.
  private def variables_and_constants
    Dir.glob("#{LIB}/**/*.rb").flat_map do |path|
      File.foreach(path).with_index(1).flat_map do |line, number|
        next [] if line.lstrip.start_with?("#")

        names = line.scan(/(?<![\w@])@{1,2}([a-z_]\w*)/i).flatten
        names += line.scan(/\A\s*(?:class|module)\s+([A-Z]\w*)|\A\s*([A-Z]\w*)\s*=(?![=~>])/).flatten.compact
        names.map { |name| [name, "#{path.delete_prefix("#{LIB}/")}:#{number}"] }
      end
    end
  end

  private def says_this?(name) = name.match?(THIS) || name.match?(THIS_IN_CAMEL_CASE)

  private def offenders(&rule)
    defined_methods.select { |name, _| rule.call(name.delete_suffix("?").delete_suffix("!").delete_suffix("=")) }
                   .map { |name, where| "#{where}  #{name}" }
  end

  private def encoder_name?(name, where) = ENCODER_NAMES.any? { |encoder, names| where.start_with?(encoder) && names.include?(name) }

  private def assert_none(found, why)
    assert_empty found, "#{why}\n#{found.join("\n")}"
  end

  def test_no_method_name_reads_as_prose
    assert_none offenders { |name| name.match?(ARTICLE) },
                "These names use an article (the_, a_, an_). Name what the method does instead:"
  end

  def test_no_method_name_starts_with_a_verb_that_says_nothing
    assert_none offenders { |name| name.match?(VAGUE_VERB) },
                "These names start with a verb that hides what happens. Say what is raised, " \
                "emitted, allocated or returned:"
  end

  def test_no_method_name_is_a_sentence
    assert_none offenders { |name| name.delete_prefix("_").split("_").size > MOST_WORDS },
                "These names are #{MOST_WORDS + 1} words or more. Name the thing, do not narrate it:"
  end

  def test_no_name_says_this
    found = offenders { |name| says_this?(name) }
    found += variables_and_constants.select { |name, _| says_this?(name) }.map { |name, where| "#{where}  #{name}" }
    assert_none found, "These names say \"this\". Say which one is meant (and its unit):"
  end

  def test_no_method_name_is_a_two_letter_abbreviation
    found = offenders { |name| name.length <= 2 && !SHORT_NAMES.include?(name) }
    found.reject! do |offender|
      where, name = offender.split
      encoder_name?(name, where)
    end
    assert_none found, "These names are abbreviations. Spell out what they hold or do:"
  end

  # A large class here is many modules mixed into one (the builder, a console's lowering), each kept
  # under the class. Where two of them define one name, the one mixed in later answers the other's
  # calls too, and Ruby says nothing.
  def test_no_two_modules_of_one_class_define_the_same_method
    # Each class's own name is asked of Module: a game a test loaded can define a `name` of its own.
    name_of = Module.instance_method(:name)
    classes = ObjectSpace.each_object(Class).select { |each| name_of.bind_call(each)&.start_with?("VBlank::") }
    found = classes.flat_map do |mixed|
      defined = mixed.included_modules.select { |part| part.name&.start_with?("#{mixed.name}::") }.flat_map do |part|
        (part.instance_methods(false) + part.private_instance_methods(false)).map { |name| [name, part.name] }
      end
      defined.group_by(&:first).values.select { |both| both.size > 1 }.map { |both| "#{both.map(&:last).join(' and ')}  #{both.dig(0, 0)}" }
    end
    assert_none found, "These names are defined twice in one class, so one replaces the other. Rename one:"
  end
end
