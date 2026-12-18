# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# A format's routine on the compiler changes a `block.variable` with `write_value` and
# `write_increase`. The older `store!` and `increase!` are gone from a routine's counter, so the
# build says which methods to use.
class TestUnpackingFormatVariableMethods < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  # A format written with +setter+ and +adder+, loaded as Ruby loads a game's file.
  def self.format_source(name, setter, adder)
    <<~RUBY
      module #{name}
        extend VBlank::Original::Packing::Format
        unpacks :#{name.downcase}

        def self.routine(block)
          at = block.variable(:#{name.downcase}_at)
          at.#{setter}(block.from)
          block.expect_size(2)
          block.repeat(2, stop_when: block.finished) do
            block.write(block.byte(at))
            at.#{adder}(1)
          end
        end
      end
    RUBY
  end

  FORMATS = begin
    folder = Dir.mktmpdir("variable_formats")
    { "OldNames" => %w[store! increase!], "NewNames" => %w[write_value write_increase] }.each do |name, (setter, adder)|
      path = File.join(folder, "#{name.downcase}.rb")
      File.write(path, format_source(name, setter, adder))
      load path
    end
    true
  end

  def test_the_methods_a_routine_variable_has_change_it
    Dir.mktmpdir do |folder|
      pack = pack_of("NewNames") { |format| format_game(copy_of(folder, [7, 9].pack("C*")), format, "newnames") }

      assert_includes pack.bytes.join(","), "7,9"
    end
  end

  def test_store_and_increase_name_the_methods_to_use
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [7, 9].pack("C*"))
      error = assert_raises(VBlank::RubyCompiler::Refused) do
        pack_of("OldNames") { |format| format_game(from, format, "oldnames") }
      end

      assert_match(/store!/, error.message)
      assert_match(/write_value/, error.message)
      assert_match(/write_increase/, error.message)
    end
  end

  private

  def format_game(from, format, name)
    proc do
      pack = data_pack(from: from, version: "1", formats: [format]) do |slots|
        slots.numbers :out, count: 2, width: :byte, signed: false
        slots.fill_from_copy do |copy, given|
          case name
          when "oldnames" then copy.unpack_oldnames at: 0, into: given[:out]
          else copy.unpack_newnames at: 0, into: given[:out]
          end
        end
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

  def pack_of(name)
    game = yield Object.const_get(name)
    VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game)).made_data_pack_file
  end
end
