# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "timeout"
require "tmpdir"
require "digest"
require "fileutils"

# The games recordings were made on, kept in the folder of recordings (Live::KeptGames). These need
# no game that runs; test_kept_games_play.rb records and films real ones.
class TestKeptGames < Minitest::Test
  InputRecorder = VBlank::Live::InputRecorder
  InputRecording = VBlank::Live::InputRecording
  KeptGames = VBlank::Live::KeptGames
  RecordingVideo = VBlank::Live::RecordingVideo

  # What a keeper asks of a game (LiveGame), for a game that is only its text.
  Game = Data.define(:recorded_source) do
    def source_digest = Digest::SHA256.hexdigest(recorded_source)
    def handed_digest = nil
  end

  ONE = "puts 1\n"
  TWO = "puts 2\n"
  A = Digest::SHA256.hexdigest(ONE)
  B = Digest::SHA256.hexdigest(TWO)

  private def write_recording(folder, name, game, data: nil, build: "c" * 64)
    File.join(folder, "#{name}.recording").tap do |path|
      File.write(path, "vblank-recording 1\ntitle T\nmade 2026-12-27 10:00:00\nrate 60 1\n#{"data #{data}\n" if data}" \
                       "#{"game #{game}\n" if game}state 2\nvblank-state 1\nbuild gba #{build}\n60 0\nend\n")
    end
  end

  # One short recording of +game+, its keeper's work done when this returns.
  private def record(game, folder, keeper: KeptGames::Keeper.new, notices: [])
    recorder = InputRecorder.new(folder: folder, title: "Kept", keeper: keeper, on_notice: ->(words) { notices << words })
    recorder.begin_play(Rational(1, 60), game)
    recorder.toggle
    recorder.boundary(state_loaded: false) { "vblank-state 1\nbuild gba #{"c" * 64}\n" }
    recorder.read([0], nil)
    recorder.end_play
    recorder.path
  end

  private def games_in(folder) = Dir.children(folder).grep(/\.game\.rb\z/).sort

  private def full_disk
    ->(path, bytes) do
      File.binwrite(path, bytes[0, 10])
      raise Errno::ENOSPC
    end
  end

  # --- kept as a recording starts ---

  def test_a_recording_keeps_the_game_it_was_made_on_once
    Dir.mktmpdir do |folder|
      first = record(Game.new(ONE), folder)
      second = record(Game.new(ONE), folder)

      assert_equal ["#{A}.game.rb"], games_in(folder)
      assert_equal ONE, File.binread(File.join(folder, "#{A}.game.rb"))
      assert_equal [A, A], [first, second].map { |path| InputRecording.read(path).game }
    end
  end

  # VBlank's runtime can change while a game, and so its build's digest, does not.
  def test_a_changed_game_of_the_same_build_is_kept_beside_the_old_one
    Dir.mktmpdir do |folder|
      record(Game.new(ONE), folder)
      record(Game.new(TWO), folder)

      assert_equal ["#{A}.game.rb", "#{B}.game.rb"].sort, games_in(folder)
    end
  end

  def test_the_state_is_in_the_file_before_the_game_is_kept
    Dir.mktmpdir do |folder|
      seen = []
      keeper = Object.new
      keeper.define_singleton_method(:recording_started) do |where, _game|
        seen << File.read(Dir[File.join(where, "*.recording")].first)
      end
      keeper.define_singleton_method(:recording_ended) { |_folder| nil }
      keeper.define_singleton_method(:take_problem) { nil }
      keeper.define_singleton_method(:wait) { nil }

      record(Game.new(ONE), folder, keeper: keeper)

      assert_match(/^game #{A}\nstate .*^build gba /m, seen.fetch(0))
    end
  end

  def test_the_next_recording_waits_for_the_game_still_being_written
    Dir.mktmpdir do |folder|
      slow = ->(path, bytes) do
        sleep 0.2
        File.binwrite(path, bytes)
      end
      keeper = KeptGames::Keeper.new(write: slow, wait_seconds: 30)
      write_recording(folder, "one", A)

      keeper.recording_started(folder, Game.new(ONE))
      keeper.recording_started(folder, Game.new(TWO))

      assert_path_exists File.join(folder, "#{A}.game.rb")
      keeper.wait
    end
  end

  # --- which Ruby makes a video ---

  private def choose(folder, game:, running:, build_matches:)
    recording = InputRecording.read(write_recording(folder, "chosen", game))
    KeptGames.choose(recording, folder: folder, running: running, build_matches: build_matches)
  end

  def test_the_running_game_is_used_where_the_recording_names_it
    Dir.mktmpdir do |folder|
      KeptGames.keep(folder, A, ONE)

      assert_equal :running, choose(folder, game: A, running: A, build_matches: false)
    end
  end

  # The build's digest says nothing of the runtime, so the kept game goes before it.
  def test_the_kept_game_is_used_before_a_build_of_the_same_digest
    Dir.mktmpdir do |folder|
      write_recording(folder, "one", A)
      KeptGames.keep(folder, A, ONE)

      assert_equal ONE, choose(folder, game: A, running: B, build_matches: true)
    end
  end

  def test_the_running_game_of_the_same_build_is_used_where_nothing_was_kept
    Dir.mktmpdir do |folder|
      assert_equal :running, choose(folder, game: nil, running: B, build_matches: true)
      assert_equal :running, choose(folder, game: A, running: B, build_matches: true)
      assert_nil choose(folder, game: A, running: B, build_matches: false)

      File.write(File.join(folder, "#{A}.game.rb"), "cut")

      assert_equal :running, choose(folder, game: A, running: B, build_matches: true)
      assert_raises(RecordingVideo::Failed) { choose(folder, game: A, running: B, build_matches: false) }
    end
  end

  def test_a_changed_or_missing_pack_is_refused_in_words
    Dir.mktmpdir do |folder|
      recording = InputRecording.read(write_recording(folder, "a", A, data: Digest::SHA256.hexdigest("then")))

      changed = assert_raises(RecordingVideo::Failed) { KeptGames.refuse_changed_pack!(recording, Digest::SHA256.hexdigest("now")) }
      gone = assert_raises(RecordingVideo::Failed) { KeptGames.refuse_changed_pack!(recording, nil) }

      assert_match(/data pack has changed/, changed.message)
      assert_match(/data pack .* is not there/, gone.message)
      assert_nil KeptGames.refuse_changed_pack!(recording, Digest::SHA256.hexdigest("then"))
      assert_nil KeptGames.refuse_changed_pack!(InputRecording.read(write_recording(folder, "b", A)), "any")
    end
  end

  # --- found by its digest ---

  def test_a_damaged_kept_game_is_not_run
    Dir.mktmpdir do |folder|
      path = File.join(folder, "#{A}.game.rb")

      ["", ONE[0..-3], ONE.sub("1", "2"), "#{ONE} "].each do |bytes|
        File.binwrite(path, bytes)

        error = assert_raises(RecordingVideo::Failed, bytes) { KeptGames.fetch(folder, A) }
        assert_equal "The copy of the game kept for this recording is damaged, so no video can be made of it.", error.message
      end
    end
  end

  def test_a_game_that_was_not_kept_is_not_found
    Dir.mktmpdir do |folder|
      assert_nil KeptGames.fetch(folder, A)
      refute KeptGames.kept?(folder, A)
      assert_nil KeptGames.fetch(folder, nil)
    end
  end

  def test_a_damaged_kept_game_is_written_again_by_the_next_recording_of_it
    Dir.mktmpdir do |folder|
      File.binwrite(File.join(folder, "#{A}.game.rb"), "cut")
      write_recording(folder, "one", A)

      KeptGames.keep(folder, A, ONE)

      assert_equal ONE, KeptGames.fetch(folder, A)
    end
  end

  # A recording is a file a person can be handed, so what it names is not trusted.
  def test_a_digest_that_is_not_a_digest_names_no_file
    Dir.mktmpdir do |root|
      folder = File.join(root, "recordings")
      Dir.mkdir(folder)
      KeptGames.keep(folder, A, ONE)
      File.rename(File.join(folder, "#{A}.game.rb"), File.join(root, "planted.game.rb"))

      ["../planted", "#{A}/../../planted", "..", A.upcase, "#{A}\n"].each do |digest|
        assert_nil KeptGames.fetch(folder, digest), digest.inspect
        refute KeptGames.kept?(folder, digest), digest.inspect
      end
      assert_raises(ArgumentError) { KeptGames.keep(folder, "../planted", TWO) }
    end
  end

  # --- removed when nothing needs it ---

  # The kept games +digests+ name, written by hand so that no removal runs.
  private def plant(folder, *digests)
    digests.each { |digest| File.binwrite(File.join(folder, "#{digest}.game.rb"), digest == A ? ONE : TWO) }
  end

  def test_a_game_is_removed_when_no_recording_needs_it
    Dir.mktmpdir do |folder|
      plant(folder, A, B)
      one = write_recording(folder, "one", A)
      two = write_recording(folder, "two", A)
      three = write_recording(folder, "three", B)
      File.write(File.join(folder, "#{B}.game.rb.123.writing"), "half")

      KeptGames.sweep(folder)
      assert_equal ["#{A}.game.rb", "#{B}.game.rb"].sort, games_in(folder)
      refute Dir.children(folder).any? { |name| name.end_with?(".writing") }

      File.delete(one)
      KeptGames.sweep(folder)
      assert_equal ["#{A}.game.rb", "#{B}.game.rb"].sort, games_in(folder)

      File.delete(two)
      KeptGames.sweep(folder)
      assert_equal ["#{B}.game.rb"], games_in(folder)

      File.delete(three)
      KeptGames.sweep(folder)
      assert_empty games_in(folder)
    end
  end

  # A folder cannot be read as a file, on any system, which stands in for a recording that cannot.
  def test_no_game_is_removed_where_a_recording_cannot_be_read
    Dir.mktmpdir do |folder|
      plant(folder, A)
      Dir.mkdir(File.join(folder, "one.recording"))

      assert_raises(SystemCallError) { KeptGames.sweep(folder) }

      assert_equal ["#{A}.game.rb"], games_in(folder)
    end
  end

  def test_unneeded_games_are_removed_before_a_game_is_written
    Dir.mktmpdir do |folder|
      plant(folder, B)
      there = nil
      full = ->(_path, _bytes) do
        there = games_in(folder)
        raise Errno::ENOSPC
      end

      assert_raises(Errno::ENOSPC) { KeptGames.keep(folder, A, ONE, write: full) }

      assert_equal [], there
    end
  end

  def test_the_end_of_a_recording_removes_what_no_recording_needs
    Dir.mktmpdir do |folder|
      plant(folder, B)

      KeptGames::Keeper.new.recording_ended(folder)

      assert_empty games_in(folder)
    end
  end

  # Another vblank run keeps a game while it holds the folder's lock. The window does not wait for
  # it.
  def test_nothing_is_removed_and_nothing_waits_while_another_holds_the_folder
    Dir.mktmpdir do |folder|
      plant(folder, A)
      [File::LOCK_EX, File::LOCK_SH].each do |kind|
        File.open(File.join(folder, KeptGames::LOCK), "a") do |lock|
          lock.flock(kind)
          # The guard only catches a removal that waits for the lock.
          Timeout.timeout(30) { KeptGames.sweep(folder) }
          assert_equal ["#{A}.game.rb"], games_in(folder)
        end
      end

      KeptGames.sweep(folder)
      assert_empty games_in(folder)
    end
  end

  def test_a_game_being_kept_behind_the_lock_holds_the_window_only_a_short_while
    Dir.mktmpdir do |folder|
      write_recording(folder, "one", A)
      keeper = KeptGames::Keeper.new(wait_seconds: 0.05)
      File.open(File.join(folder, KeptGames::LOCK), "a") do |lock|
        lock.flock(File::LOCK_EX)
        # The guard only catches a wait with no limit.
        Timeout.timeout(30) do
          keeper.recording_started(folder, Game.new(ONE))
          keeper.recording_started(folder, Game.new(ONE))
          keeper.recording_ended(folder)
          keeper.wait
        end
        assert_empty games_in(folder)
      end
    end
  end

  # Windows refuses to remove a file another program has open.
  def test_a_game_that_cannot_be_removed_now_is_left_and_the_others_go
    Dir.mktmpdir do |folder|
      plant(folder, A, B)
      held = ->(path) do
        raise Errno::EACCES if File.basename(path).start_with?(A)

        File.delete(path)
      end

      KeptGames.sweep(folder, delete: held)

      assert_equal ["#{A}.game.rb"], games_in(folder)
    end
  end

  # --- a full disk ---

  def test_a_game_the_disk_has_no_room_for_leaves_no_part_of_it
    Dir.mktmpdir do |folder|
      assert_raises(Errno::ENOSPC) { KeptGames.keep(folder, A, ONE, write: full_disk) }

      assert_equal [KeptGames::LOCK], Dir.children(folder)
    end
  end

  def test_a_full_disk_loses_the_kept_game_and_not_the_recording_and_says_so_for_each
    Dir.mktmpdir do |folder|
      keeper = KeptGames::Keeper.new(write: full_disk)
      notices = []

      first = record(Game.new(ONE), folder, keeper: keeper, notices: notices)
      record(Game.new(TWO), folder, keeper: keeper, notices: notices)

      assert_predicate InputRecording.read(first), :complete?
      assert_empty games_in(folder)
      refute Dir.children(folder).any? { |name| name.end_with?(".writing") }
      assert_equal ["The disk is full. Make this video before you change the game."] * 2, notices
    end
  end

  def test_a_game_that_cannot_be_kept_is_told_without_the_disk
    Dir.mktmpdir do |folder|
      refused = ->(_path, _bytes) { raise Errno::EACCES }
      notices = []

      record(Game.new(ONE), folder, keeper: KeptGames::Keeper.new(write: refused), notices: notices)

      assert_equal ["Make this video before you change the game."], notices
    end
  end
end
