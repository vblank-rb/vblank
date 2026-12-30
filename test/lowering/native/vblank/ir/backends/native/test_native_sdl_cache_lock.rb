# frozen_string_literal: true

require "test_helper"
require "running_child"
require "tmpdir"

# The lock on the folder the desktop builds keep SDL compiled in (Native::Zig): taken shared by
# every build and exclusively to compile SDL there and to clear it. zig is stood in for, so these
# play where zig is not installed and take no time to compile.
class TestNativeSdlCacheLock < Minitest::Test
  include RunningChild

  # Far longer than the child takes. It only catches a lock that is never got.
  SECONDS_TO_LOCK = 60

  # Compiling SDL is writing the record of it, noted in the folder's parent each time.
  STAND_IN = <<~RUBY
    require "vblank/ir/backends/native/zig"

    ZIG = VBlank::IR::Backends::Native::Zig
    def ZIG.sdl_cache_key = "stand-in"

    def ZIG.compile_sdl_into(kept, record, _target)
      File.open(File.join(File.dirname(kept), "compiles"), "a") { |log| log.puts "compiled" }
      sleep 0.5
      FileUtils.mkdir_p(File.join(kept, "o", "sdl"))
      File.write(record, "o/sdl")
    end
  RUBY

  private def build(code, folder) = ruby_within(SECONDS_TO_LOCK, STAND_IN + code, env: { "VBLANK_CACHE_NATIVE_PATH" => folder })

  private def kept(folder) = File.join(folder, "sdl-cache-stand-in-this-computer")

  private def compiles(folder) = File.readlines(File.join(folder, "compiles")).size

  def test_a_first_build_compiles_sdl_and_a_later_one_finds_it
    Dir.mktmpdir do |folder|
      2.times { build("ZIG.with_sdl_cache(nil) { |kept| puts kept }", folder) }

      assert_equal 1, compiles(folder)
    end
  end

  def test_a_first_build_that_wants_the_folder_alone_gets_it
    Dir.mktmpdir do |folder|
      build("ZIG.with_sdl_cache_alone(nil) { |kept| puts kept }", folder)

      assert_equal 1, compiles(folder)
    end
  end

  # Two that find no record at once: one compiles, and the other looks again once it has the lock.
  def test_two_first_builds_at_once_compile_sdl_once
    Dir.mktmpdir do |folder|
      Array.new(2) { Thread.new { build("ZIG.with_sdl_cache(nil) { |kept| puts kept }", folder) } }.each(&:join)

      assert_equal 1, compiles(folder)
    end
  end

  def test_a_folder_grown_too_big_is_cleared_of_all_but_sdl
    Dir.mktmpdir do |folder|
      build(<<~RUBY, folder)
        ZIG.with_sdl_cache(nil, most_bytes: 0) do |kept|
          FileUtils.mkdir_p(File.join(kept, "o", "game"))
          File.write(File.join(kept, "o", "game", "part"), "x")
        end
      RUBY

      assert_equal ["sdl"], Dir.children(File.join(kept(folder), "o"))
    end
  end

  # A lock file is no input to a game's data pack, and Windows does not let a process read one
  # that another holds. The older folder makes the build open a lock that is not its own too.
  def test_the_sdl_cache_s_files_are_not_noted_as_read
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p(File.join(folder, "sdl-cache-older-this-computer"))

      printed = build(<<~RUBY, folder)
        require "vblank"
        ZIG.with_sdl_cache(nil, most_bytes: 0) { nil }
        noted = VBlank::Original::FilesRead.read_in_process
        puts noted.select { |path| path.start_with?(File.expand_path(ENV.fetch("VBLANK_CACHE_NATIVE_PATH"))) }
      RUBY

      assert_equal "", printed
    end
  end

  # A second build's handle on the lock is what another process holds, so one process shows it.
  def test_nothing_is_cleared_while_another_build_is_in_the_folder
    Dir.mktmpdir do |folder|
      build(<<~RUBY, folder)
        ZIG.with_sdl_cache(nil) do
          ZIG.with_sdl_cache(nil, most_bytes: 0) do |kept|
            FileUtils.mkdir_p(File.join(kept, "o", "game"))
            File.write(File.join(kept, "o", "game", "part"), "x")
          end
        end
      RUBY

      assert_equal %w[game sdl], Dir.children(File.join(kept(folder), "o")).sort
    end
  end
end
