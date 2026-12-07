# frozen_string_literal: true

require "test_helper"

# What a `save_data` record costs the Color's 8K of work memory. A record keeps its snapshot in
# save memory there (Builder::SaveJobs), so what it costs does not grow with what it keeps: the
# list it keeps is the game's own and is counted with the game. On the Advance, which has
# a roomy memory beside the quick one, the snapshot stays in work memory and grows with the record.
class TestSaveDataWorkMemoryOnTheColor < Minitest::Test
  # How many bytes of work memory the lists a game declares take on +console+ (Console::Kit#list_bytes),
  # which is what the build's memory check adds up.
  private def list_bytes(program, console)
    kit = VBlank::Console.for(console)
    sizes = {}
    program.walk do |node|
      sizes[node.name] = kit.list_bytes(node.capacity, node.width || :word, ring: false) if node.kind == :list_new
    end
    sizes.values.sum
  end

  # A game that keeps a list of +bytes+ bytes in a record, or only has the list.
  private def game_keeping(bytes, record:)
    VBlank.game("KEEPS", consoles: %i[gba gbc]) do
      scores = list :scores, capacity: bytes, width: :byte, full_of: 0
      files = save_data(:file) { keep scores } if record
      game_loop do
        scores[0] = 1 if pressed(:b)
        files[0].save if record && pressed(:a)
      end
    end
  end

  # What the record adds to the lists the game would have without it, for a list of +bytes+ bytes.
  private def record_cost(bytes, console)
    with = list_bytes(game_keeping(bytes, record: true).program(console: console), console)
    without = list_bytes(game_keeping(bytes, record: false).program(console: console), console)
    with - without
  end

  # The variables a program names, as the build's memory check counts them: each takes a word of the Color's
  # work memory. Which kinds of node name one is the check's own table (Guardrails::Checks::IwramBudget),
  # so the loops of `every` and `after` are counted here too.
  private def variable_count(program)
    names = {}
    program.walk do |node|
      VBlank::IR::Guardrails::Checks::IwramBudget::VARIABLES_OF[node.kind]&.call(node)&.each { |name| names[name] = true }
    end
    names.size
  end

  # The most variables the machinery behind one record may add. What it keeps, the table of places and the
  # queue of saves each take some; a variable here is a word of 8K.
  RECORD_VARIABLES = 60

  def test_a_record_adds_few_variables_to_the_color
    with = variable_count(game_keeping(130, record: true).program(console: :gbc))
    without = variable_count(game_keeping(130, record: false).program(console: :gbc))

    assert_operator with - without, :<=, RECORD_VARIABLES
  end

  def test_a_record_costs_the_color_the_same_whatever_it_keeps
    small = record_cost(130, :gbc)
    big = record_cost(1000, :gbc)

    assert_in_delta small, big, 8, "a 1000-byte record cost #{big} bytes and a 130-byte one #{small}"
  end

  def test_a_record_keeps_its_snapshots_in_work_memory_on_the_advance
    growth = record_cost(1000, :gba) - record_cost(130, :gba)

    assert_operator growth, :>=, 2 * (1000 - 130), "two snapshots of the record, the Advance's roomy memory"
  end
end
