# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# A part of an unpacking that lays out what it unpacks from its class's own methods: collections
# worked out from constants alone, built with `map` and `<<`. The unpacking runs once, over values
# fixed when the game is built, so Ruby works each of them out as Ruby does.
module SetupCollections
  Job = Data.define(:at, :count)

  class Part
    def self.sizes = [1, 2, 3].map { |number| number * 2 }

    def self.jobs
      jobs = [Job.new(at: 0, count: 1)]
      [[1, 2], [2, 3]].each { |at, count| jobs << Job.new(at: at, count: count) }
      jobs
    end

    def widths = (0..3).map { |code| code * 2 }

    def initialize(builder, copy, pack)
      @b = builder
      @copy = copy
      @pack = pack
    end

    def fill
      sizes = @b.table(:laid_out_sizes, self.class.sizes, width: :byte)
      self.class.jobs.each { |job| @pack[:out][job.at] = sizes[job.count - 1] }
      by_code = @b.table(:laid_out_widths, widths, width: :byte)
      starts = self.class.jobs.map { |job| job.at + 1 }
      @pack[:out][3] = by_code[starts.last]
    end
  end
end

class TestUnpackingSetupCollections < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_collections_a_part_works_out_from_constants_lay_out_the_pack
    Dir.mktmpdir do |folder|
      from = original(folder)
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| SetupCollections::Part.new(self, copy, given).fill }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        fourth = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
          fourth = out[3]
        end
      end

      assert_equal [2, 4, 6, 6], [player[:first], player[:second], player[:third], player[:fourth]]
    end
  end

  private

  def packs_and_player(&game)
    packs = %i[compiled].to_h do |front_end|
      built = VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game))
      [front_end, built.made_data_pack_file]
    end
    [packs, played_game(2, :compiled, &game)]
  end
end
