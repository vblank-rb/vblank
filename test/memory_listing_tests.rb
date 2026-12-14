# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"

# What the memory listing tests of the consoles share: a listing's entries, the check that its
# totals add up, a game with a pool, and every example that names a console built for it.
module MemoryListingTests
  RUBY = RbConfig.ruby.freeze
  ROOT = VBlank.root.to_s.freeze

  # Builds every example that names the console and prints each memory's figures. It runs in a Ruby
  # of its own, since an example declares its games as it is loaded, once in a process.
  LIST_EVERY_EXAMPLE_SCRIPT = <<~'RUBY'
    require "vblank"
    require "json"
    require "stringio"
    root, console = ARGV.fetch(0), ARGV.fetch(1).to_sym
    listed = Dir[File.join(root, "examples/*.rb")].sort.flat_map do |path|
      next [] unless File.read(path).match?(/VBlank\.game\b/)

      VBlank.forget_registered_games!
      load path
      VBlank.registered_games.select { |game| game.consoles.include?(console) }.map do |game|
        rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
        regions = VBlank::Diagnostics::MemoryListing.of(rom).regions.map do |region|
          [region.name, region.total, region.used, region.free, region.entries.sum(&:bytes), region.held_back_for]
        end
        { "example" => File.basename(path), "regions" => regions }
      end
    end
    puts JSON.generate(listed)
  RUBY

  private def entries_of(listing) = listing.regions.flat_map(&:entries)

  private def assert_totals_add_up(listing)
    listing.regions.each do |region|
      assert_equal region.total, region.used + region.free, region.name
      assert_equal region.used, region.entries.sum(&:bytes), region.name
    end
  end

  private def pool_game(console)
    VBlank.game("MEMORY POOL", consoles: [console]) do
      screen :bitmap
      sparks = pool :sparks, x: 0, y: 0, capacity: 8
      step = 0
      game_loop do
        step += 1
        sparks.spawn(x: 1, y: 2) if step < 4
        sparks.each { |spark| spark.x += 1 }
      end
    end
  end

  private def assert_every_example_listed(console)
    out, err, status = Open3.capture3(RUBY, "-I", File.join(ROOT, "lib"), "-e", LIST_EVERY_EXAMPLE_SCRIPT, ROOT, console.to_s)
    assert status.success?, err
    listed = JSON.parse(out.lines.last)

    named = Dir[File.join(ROOT, "examples/*.rb")].select { |path| File.read(path).match?(/consoles: %i\[[^\]]*\b#{console}\b/) }
    assert_equal named.map { |path| File.basename(path) }.sort, listed.map { |each| each["example"] }.uniq.sort
    listed.each do |each|
      each["regions"].each do |name, total, used, free, entries, held_back_for|
        where = "#{each['example']}, #{name}"
        assert_equal used, entries, where
        # A memory that names something it holds back has that to add too.
        assert_equal total, used + free, where unless held_back_for
        assert_operator free, :>=, 0, where
      end
    end
  end
end
