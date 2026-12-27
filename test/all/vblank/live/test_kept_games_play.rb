# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "vblank/cli"
require "tmpdir"
require "digest"
require "open3"
require "fileutils"

# Real games recorded, kept (Live::KeptGames) and made into videos after they have changed.
class TestKeptGamesPlay < Minitest::Test
  # The games are built as Ruby and their source evaluated here, which sets constants the whole
  # process shares, and `vblank film` writes to the process's output.
  runs_on_the_main_ractor!

  Session = VBlank::Live::Session
  Headless = VBlank::Live::Headless
  Builder = VBlank::Builder
  InputRecorder = VBlank::Live::InputRecorder
  InputRecording = VBlank::Live::InputRecording
  KeptGames = VBlank::Live::KeptGames
  RecordingVideo = VBlank::Live::RecordingVideo
  VideoJob = VBlank::Live::VideoJob

  private def games_in(folder) = Dir.children(folder).grep(/\.game\.rb\z/).sort

  # A device with no screen that records from the first picture on.
  class RecordingDevice < Headless
    attr_reader :input_recorder

    def initialize(recorder:, **options)
      super(**options)
      @input_recorder = recorder
    end

    def show(pixels, width, height)
      super
      input_recorder.toggle if pictures.size == 1
    end
  end

  A = "a" * 64

  private def game_text(title, color)
    <<~RUBY
      VBlank.game #{title.inspect}, consoles: %i[gba] do
        n = 0
        game_loop do
          clear_screen :black
          n += 1
          draw_rect_at n % 20 * 8, 16, 16, 16, :#{color}
        end
      end
    RUBY
  end

  # The game written in `game_text`, built as `vblank run` builds it: its Ruby, played.
  private def built(folder, title, color)
    file = File.join(folder, "game.rb")
    File.write(file, game_text(title, color))
    before = VBlank.registered_games.size
    load file
    program = VBlank.registered_games.drop(before).last.checked_program(err: StringIO.new, console: :gba, for_computer: true)
    VBlank::IR::Backends::Ruby.new.live_game(program)
  end

  # Records `frames` of +game+ into +folder+, keeping the game, and gives the recording's path.
  private def record(game, folder, frames: 20, keeper: KeptGames::Keeper.new, notices: [])
    recorder = InputRecorder.new(folder: folder, title: "Kept", keeper: keeper, on_notice: ->(words) { notices << words })
    Session.new(game: game).play(RecordingDevice.new(frames: frames, recorder: recorder))
    recorder.path
  end

  private def program(color)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    builder.instance_eval do
      game_loop do
        clear_screen :black
        draw_rect_at 8, 16, 16, 16, color
      end
    end
    builder.finalize_program
    builder.program
  end

  # A recording made in vblank run's window names the game written out as a script, and `vblank
  # film` asks for the SHA-256 of the game it builds: one game has one.
  def test_a_game_written_out_and_the_same_game_built_have_one_sha
    ruby = VBlank::IR::Backends::Ruby.new
    built = program(:red)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, ruby.script(built, title: "Written"))

      written = VBlank::IR::Backends::Ruby::WrittenGame.read(path).live_game

      assert_equal ruby.live_game(built).source_digest, written.source_digest
      refute_equal ruby.live_game(program(:blue)).source_digest, written.source_digest
    end
  end

  # --- `vblank film` after the game has changed ---

  # A game of its own title, so its folder of recordings is this test's, and removed after it.
  private def with_game_folder
    title = "vblank-test-kept-#{Process.pid}-#{object_id}"
    home = VBlank::Live::SDL.pref_folder(VBlank::Live::StateSlots.folder_name(title: title,
                                                                              code: VBlank::Cartridge::GameCode.for(title)))
    flunk "SDL3 is not installed: #{VBlank::Live::SDL::INSTALL_LINE}" unless home
    Dir.mktmpdir { |root| yield title, File.join(home, "recordings"), root }
  ensure
    FileUtils.rm_rf(home) if home
  end

  private def film(*arguments)
    ok = true
    out, err = capture_io do
      VBlank::CLI.start(["film", *arguments])
    rescue SystemExit => e
      ok = e.success?
    end
    [out + err, ok]
  end

  # The colour of each frame's square, read from the video at the middle of where it is.
  private def squares_of(video)
    raw, status = Open3.capture2("ffmpeg", "-v", "error", "-i", video, "-f", "rawvideo", "-pix_fmt", "rgb24", "-", binmode: true)
    assert status.success?
    Array.new(raw.bytesize / (1200 * 800 * 3)) do |frame|
      row = raw.byteslice((frame * 1200 * 800 * 3) + (24 * 5 * 1200 * 3), 1200 * 3)
      row.bytes.each_slice(3).map { |red, green, blue| red > 150 && green < 80 && blue < 80 ? :red : (blue > 150 && red < 80 ? :blue : :other) }
         .find { |colour| colour != :other }
    end
  end

  def test_film_uses_the_kept_game_when_the_game_has_changed
    skip_for_machine "ffmpeg is not installed" unless VBlank::Messages::OutsideProgram::FFMPEG.find(ENV.fetch("PATH")).usable?

    with_game_folder do |title, folder, root|
      path = record(built(root, title, :red), folder)
      file = File.join(root, "game.rb")
      File.write(file, game_text(title, :blue))

      words, ok = film(file, "--recording", path)

      assert ok, words
      assert_match(/game kept from when the recording was made/, words)
      squares = squares_of(RecordingVideo.video_path(path))
      assert_equal InputRecording.read(path).frames, squares.size
      assert_equal [:red], squares.compact.uniq
    end
  end

  def test_film_refuses_a_damaged_kept_game_and_one_that_was_not_kept
    with_game_folder do |title, folder, root|
      path = record(built(root, title, :red), folder)
      file = File.join(root, "game.rb")
      File.write(file, game_text(title, :blue))
      kept = File.join(folder, games_in(folder).first)

      File.binwrite(kept, "cut")
      words, ok = film(file, "--recording", path)
      refute ok
      assert_match(/is damaged, so no video/, words)

      File.delete(kept)
      words, ok = film(file, "--recording", path)
      refute ok
      assert_match(/another version of the game/, words)
    end
  end

  # The kept game is looked for in the game's own folder and never beside the recording, which a
  # person can be handed with anything beside it.
  def test_film_does_not_run_a_game_found_beside_a_recording
    with_game_folder do |title, folder, root|
      path = record(built(root, title, :red), folder)
      handed = File.join(root, "handed")
      FileUtils.cp_r(folder, handed)
      FileUtils.rm_rf(folder)
      file = File.join(root, "game.rb")
      File.write(file, game_text(title, :blue))

      words, ok = film(file, "--recording", File.join(handed, File.basename(path)))

      refute ok
      assert_match(/another version of the game/, words)
    end
  end

  # A kept game needs only the title of today's game file, which names the folder it is in.
  def test_film_uses_the_kept_game_when_todays_game_file_does_not_build
    ffmpeg

    with_game_folder do |title, folder, root|
      path = record(built(root, title, :red), folder)
      file = File.join(root, "game.rb")
      File.write(file, "VBlank.game #{title.inspect}, consoles: %i[gba] do\n  no_such_verb\nend\n")

      words, ok = film(file, "--recording", path)

      assert ok, words
      assert_path_exists RecordingVideo.video_path(path)
    end
  end

  # The kept game is Ruby of an earlier VBlank, played by today's library.
  def test_film_says_when_the_kept_game_cannot_be_played
    ffmpeg

    with_game_folder do |title, folder, root|
      game = built(root, title, :red)
      path = record(game, folder)
      old = "#{game.recorded_source}def rg_live_main(*) = rg_something_the_library_had\n"
      digest = Digest::SHA256.hexdigest(old)
      File.binwrite(File.join(folder, "#{digest}.game.rb"), old)
      File.write(path, File.read(path).sub(/^game .*$/, "game #{digest}"))

      words, ok = film(File.join(root, "game.rb"), "--recording", path)

      refute ok
      assert_match(/was kept, but this version of VBlank cannot play it/, words)
    end
  end

  # A shell's kept game needs no build where --pack-folder names its pack, which must be the one
  # the recording was made with.
  def test_film_takes_a_shells_kept_game_and_only_its_own_data_pack
    ffmpeg

    with_game_folder do |title, folder, root|
      path = record(built(root, title, :red).hand_file("the pack".b), folder)
      file = File.join(root, "game.rb")
      File.write(file, game_text(title, :blue))
      arguments = [file, "--recording", path, "--shell", "--pack-folder", root]

      words, ok = film(*arguments)
      refute ok
      assert_match(/data pack that this recording was made with is not there/, words)

      File.binwrite(File.join(root, "data.pack"), "another pack")
      words, ok = film(*arguments)
      refute ok
      assert_match(/data pack has changed/, words)

      File.binwrite(File.join(root, "data.pack"), "the pack")
      words, ok = film(*arguments)
      assert ok, words
    end
  end

  def test_film_refuses_another_console_than_the_recordings
    ffmpeg

    with_game_folder do |title, folder, root|
      path = record(built(root, title, :red), folder)
      file = File.join(root, "game.rb")
      File.write(file, game_text(title, :red).sub("%i[gba]", "%i[gba gbc]"))

      words, ok = film(file, "--recording", path, "--console", "gbc")

      refute ok
      assert_match(/made on the Game Boy Advance\. Leave out --console, or write --console gba\./, words)
      refute_match(/another version/, words)
    end
  end

  def test_films_help_says_to_leave_a_recording_in_its_folder
    words, ok = film_help

    assert ok, words
    assert_match(/Leave a recording\s+in that folder until its video is made/, words)
  end

  private def film_help
    out, err = capture_io { VBlank::CLI.start(%w[help film]) }
    [out + err, true]
  end

  # --- an old game under today's library ---

  private def ffmpeg
    RecordingVideo.find_ffmpeg
  rescue RecordingVideo::Failed => e
    skip_for_machine e.message
  end

  def test_a_kept_game_that_today_cannot_play_is_refused_in_words
    Dir.mktmpdir do |root|
      game = built(root, "Kept Old", :red)
      path = record(game, File.join(root, "recordings"))
      missing = "#{game.source}\ndef rg_live_main(*) = rg_something_the_library_had\n"

      [missing, "def broken(\n"].each do |source|
        outcome = VideoJob.start(path, source: source, out: RecordingVideo.video_path(path), ffmpeg: ffmpeg,
                                       kept: true).wait

        assert_equal :failed, outcome.state
        assert_match(/was kept, but this version of VBlank cannot play it/, outcome.words)
        refute_match(/NoMethodError|SyntaxError|undefined/, outcome.words)
      end
    end
  end
end
