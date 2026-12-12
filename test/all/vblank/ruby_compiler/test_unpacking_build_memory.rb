# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "made_up_original"
require "unpacking_builders"

# What the build of a data pack's unpacking leaves behind. The compiler keeps what a build writes by
# the token of the block that is built, in a table that does not let go of an entry whose value
# reaches its key, so a builder kept there stays in memory with its program and its walks as long
# as the process runs: a big port's build then holds gigabytes after it ends.
class TestUnpackingBuildMemory < Minitest::Test
  include MadeUpOriginal

  runs_on_the_main_ractor! # Looks at every object of the process, which a Ractor cannot

  # The builders the compiler keeps by block (a build's own) that are new since +before+.
  private def kept_builders_since(before)
    ObjectSpace.each_object(VBlank::RubyCompiler::GameBlock::Kept).reject { |kept| before.include?(kept) }.filter_map(&:builder)
  end

  def test_the_compiler_keeps_no_builder_of_an_unpacking_once_it_is_built
    Dir.mktmpdir do |folder|
      before = ObjectSpace.each_object(VBlank::RubyCompiler::GameBlock::Kept).to_a
      builder = Object.new.extend(UnpackingBuilders::Compiled).instance_eval do
        unpacking_builder(options: VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true))
      end
      builder.data_pack(from: original(folder), version: "1") do |slots|
        slots.numbers :out, count: 2, width: :byte, signed: false
        slots.fill_from_copy { |_copy, given| given[:out][0] = 1 }
      end
      release = VBlank::Original::Release.from("Test", { "sha1" => SHA1, "size" => COPY_SIZE })
      builder.declared_data_pack.unpacking(release: release)

      assert_empty kept_builders_since(before), "the build of an unpacking left its builder kept"
    end
  end
end
