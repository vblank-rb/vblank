# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "tmpdir"
require "rbconfig"

# Recording a game played live, as its buttons and clock, and playing it again with no window: the
# replay must hand over the pictures and samples the player's own device was handed.
class TestInputRecording < Minitest::Test
  # The game is built as Ruby and its source evaluated here, which sets constants the whole process
  # shares, and a child process is started and killed.
  runs_on_the_main_ractor!

  Session = VBlank::Live::Session
  Headless = VBlank::Live::Headless
  InputRecorder = VBlank::Live::InputRecorder
  InputRecording = VBlank::Live::InputRecording
  InputReplay = VBlank::Live::InputReplay
  StateRequest = VBlank::Live::WindowMenu::StateRequest
  StateSlots = VBlank::Live::StateSlots

  RUBY = RbConfig.ruby
  # A child that loads the library without the bundle this run has.
  PROGRAM_ENVIRONMENT = VBlank::IR::Backends::Ruby::PROGRAM_ENVIRONMENT

  # A device with no screen that records as the window does: F8 is pressed while pictures named in
  # +toggles+ are shown (the first picture is 1), and states are asked for on the boundaries +asks+
  # names (the first is 1).
  class RecordingDevice < Headless
    attr_reader :input_recorder, :said, :clock_reads
    attr_accessor :times

    def initialize(recorder:, toggles: [], asks: {}, slots: nil, times: nil, **options)
      super(**options)
      @input_recorder = recorder
      @toggles = toggles
      @asks = asks
      @slots = slots
      @times = times
      @boundaries = 0
      @readings = 0
      @said = []
    end

    # The pictures shown, 0 first, whose boundary's buttons were recorded.
    attr_reader :recorded

    def show(pixels, width, height)
      super
      input_recorder.toggle if @toggles.include?(pictures.size)
    end

    def held_buttons(pass)
      # The recording starts at the boundary after the one whose picture F8 was pressed on.
      (@recorded ||= []) << (pictures.size - 1) if input_recorder.recording? && pictures.size > @toggles.first
      super
    end

    def computer_time = times&.call(pictures.size)
    def respond_to?(name, private_too = false) = name == :computer_time && !times ? false : super

    def take_state_request = @asks[(@boundaries += 1)]

    def state_saved(slot, text) = @slots.write(slot, text)

    def state_to_load(slot)
      @slots.read(slot).tap { |text| @said << "no state in #{slot}" if text.nil? }
    end

    def state_loaded(slot) = @said << "loaded #{slot}"
    def state_refused(words) = @said << words
  end

  # What a replay handed over, a frame at a time.
  Played = Data.define(:pixels, :left, :right)

  private def program(console: :gba, &game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  # A game whose picture and sound depend on the passes counted, the random numbers and A.
  private def busy_program
    program do
      n = 0
      held_count = 0
      game_loop do
        clear_screen :black
        n += 1
        held_count += 1 if held(:a)
        beep :blip if n % 3 == 0
        draw_rect_at n, 0, 1, 1, :red
        draw_rect_at held_count, 2, 1, 1, :green
        draw_rect_at rand(0..200), 4, 1, 1, :white
      end
    end
  end

  private def recorder(folder, **options) = InputRecorder.new(folder: folder, title: "Busy", **options)

  private def play(program, device)
    game = VBlank::IR::Backends::Ruby.new.live_game(program)
    Session.new(game: game).play(device)
    game
  end

  private def replay(program, path, game: VBlank::IR::Backends::Ruby.new.live_game(program))
    played = []
    InputReplay.new(InputRecording.read(path)).play(game) do |pixels, left, right|
      played << Played.new(pixels: pixels.dup, left: left.dup, right: right.dup)
    end
    played
  end

  private def assert_same_play(device, played)
    assert_equal device.recorded.size, played.size, "one frame for each recorded reading"
    device.recorded.zip(played).each_with_index do |(picture, frame), at|
      assert_equal device.pictures[picture].pixels, frame.pixels, "picture of recorded frame #{at}"
      assert_equal device.sounds[picture], frame.left, "sound of recorded frame #{at}"
    end
  end

  def test_a_replay_shows_and_sounds_what_the_player_had
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      device = RecordingDevice.new(frames: 40, recorder: record, toggles: [7, 30],
                                   buttons: { 9 => [:a], 10 => [:a], 20 => [:a] })
      play(busy_program, device)

      assert_equal 22, device.recorded.size
      assert_same_play(device, replay(busy_program, record.path))
      assert_operator device.sounds[device.recorded.first].uniq.size, :>, 1, "the first recorded frame has a sound in it"
    end
  end

  def test_a_play_that_ends_while_recording_keeps_a_whole_file
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      device = RecordingDevice.new(frames: 20, recorder: record, toggles: [3])
      play(busy_program, device)

      refute_predicate record, :recording?
      assert_predicate InputRecording.read(record.path), :complete?
      assert_same_play(device, replay(busy_program, record.path))
    end
  end

  # A boundary that only ends a frame held up by a timer's handler still reads buttons.
  def test_a_held_up_frame_has_a_reading_of_its_own
    held_up = program do
      n = 0
      held_count = 0
      slow = timer :slow, per_second: 7
      slow.on_tick { wait_vblank }
      game_loop do
        clear_screen :black
        n += 1
        held_count += 1 if held(:a)
        draw_rect_at n, 0, 1, 1, :red
        draw_rect_at held_count, 2, 1, 1, :green
      end
    end
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      buttons = (1..60).select(&:even?).to_h { |pass| [pass, [:a]] }
      device = RecordingDevice.new(frames: 60, recorder: record, toggles: [2], buttons: buttons)
      game = VBlank::IR::Backends::Ruby.new.live_game(held_up).count_calls(:rg_timers_frame_inside_wait)
      Session.new(game: game).play(device)

      assert_operator game.call_counts[:rg_timers_frame_inside_wait], :>, 0, "a handler waited"
      assert_same_play(device, replay(held_up, record.path))
    end
  end

  def test_a_clock_that_changes_mid_recording_is_replayed
    clocked = program do
      game_loop do
        clear_screen :black
        now = clock
        draw_rect_at now.second, 2, 1, 1, :white
        draw_rect_at now.minute, 4, 1, 1, :red
      end
    end
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      times = ->(shown) { Time.new(2031, 5, 17, 8, shown / 10, shown / 3) }
      device = RecordingDevice.new(frames: 30, recorder: record, toggles: [2], times: times)
      play(clocked, device)

      assert_operator File.readlines(record.path).count { |line| line.start_with?("clock ") }, :>, 3
      assert_same_play(device, replay(clocked, record.path))
    end
  end

  def test_states_loaded_while_recording_are_replayed_at_their_boundaries
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      slots = StateSlots.new(folder: folder)
      asks = { 6 => StateRequest.new(action: :save, slot: 1), 14 => StateRequest.new(action: :save, slot: 2),
               20 => StateRequest.new(action: :load, slot: 1), 28 => StateRequest.new(action: :load, slot: 2),
               32 => StateRequest.new(action: :load, slot: 9) }
      device = RecordingDevice.new(frames: 40, recorder: record, toggles: [3], asks: asks, slots: slots,
                                   buttons: { 8 => [:a], 9 => [:a], 25 => [:a] })
      play(busy_program, device)

      assert_equal ["loaded 1", "loaded 2", "no state in 9"], device.said
      assert_equal 3, File.readlines(record.path).count { |line| line.start_with?("state ") }
      assert_same_play(device, replay(busy_program, record.path))
    end
  end

  def test_a_state_refused_writes_nothing_and_the_recording_goes_on
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "state-2"), "vblank-state 1\nbuild gba 0123456789abcdef\n")
      record = recorder(folder)
      device = RecordingDevice.new(frames: 20, recorder: record, toggles: [3], slots: StateSlots.new(folder: folder),
                                   asks: { 9 => StateRequest.new(action: :load, slot: 2) })
      play(busy_program, device)

      assert_match(/another build/, device.said.first)
      assert_equal 1, File.readlines(record.path).count { |line| line.start_with?("state ") }
      assert_same_play(device, replay(busy_program, record.path))
    end
  end

  def test_two_players_and_a_trigger_pulled_part_way_are_replayed
    two = program(console: :ps1) do
      game_loop do
        clear_screen :black
        draw_rect_at pulled(:l2, player: 2), 2, 1, 1, :white
        draw_rect_at pulled(:l2), 4, 1, 1, :red
        draw_rect_at 9, 6, 1, 1, :green if held(:a, player: 2)
      end
    end
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      buttons = (1..20).to_h { |pass| [pass, [{ p2_l2: 3 * pass }, { l2: pass }, (:p2_a if pass.even?)].compact] }
      device = RecordingDevice.new(frames: 20, recorder: record, toggles: [2], buttons: buttons)
      play(two, device)

      assert_equal 2, InputRecording.read(record.path).runs.last.masks.size
      assert_same_play(device, replay(two, record.path))
    end
  end

  # The light's darkness is worked out between frames, so the first replayed picture has it only if
  # the state the recording began from holds it.
  def test_a_recording_of_a_game_with_a_light_replays_from_its_first_frame
    lit = program do
      screen :tiled
      image(:red_t, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:white_t, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :set, "#" => :red_t, "." => :white_t
      background :field, tiles: :set, map: Array.new(32) { |row| Array.new(32) { |col| (row + col).odd? ? "#" : "." }.join }
      light = spotlight at: [20, 40], radius: 30, dark: 80
      x = 20
      game_loop do
        x += 3
        light.move_to x, 40
        wait_vblank
      end
    end
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      device = RecordingDevice.new(frames: 30, recorder: record, toggles: [8])
      play(lit, device)

      assert_same_play(device, replay(lit, record.path))
    end
  end

  def test_a_replay_runs_in_a_ractor
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      device = RecordingDevice.new(frames: 12, recorder: record, toggles: [3])
      play(busy_program, device)
      source = VBlank::IR::Backends::Ruby.new.live_source(busy_program)
      game_class = VBlank::IR::Backends::Ruby::LiveGame.shareable_class(source)

      shown = Ractor.new(game_class, record.path.dup.freeze) do |made, path|
        pictures = []
        game = VBlank::IR::Backends::Ruby::LiveGame.new(nil, game_class: made)
        InputReplay.new(InputRecording.read(path)).play(game) { |pixels, _left, _right| pictures << pixels.dup }
        pictures
      end.value

      assert_equal device.recorded.map { |at| device.pictures[at].pixels }, shown
    end
  end

  def test_a_replay_leaves_the_games_save_memory_alone
    saving = program do
      best = save_var :best, 0
      game_loop do
        clear_screen :black
        best += 1
      end
    end
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      device = RecordingDevice.new(frames: 200, recorder: record, toggles: [3])
      play(saving, device)
      game = VBlank::IR::Backends::Ruby.new.live_game(saving)
      asked = save_memory_calls(game)
      replay(saving, record.path, game: game)

      assert_empty asked, "writing a save file takes the game's bytes, which a replay never asks for"
      assert_equal [File.basename(record.path)], Dir.children(folder)
    end
  end

  # The calls on +game+ that keeping its save memory in a file makes, each named as it happens.
  private def save_memory_calls(game)
    asked = []
    %i[load_save save_bytes save_file_written].each do |name|
      game.singleton_class.prepend(Module.new do
        define_method(name) do |*arguments|
          asked << name
          super(*arguments)
        end
      end)
    end
    asked
  end

  def test_a_recording_made_on_another_build_is_refused_in_words
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      play(busy_program, RecordingDevice.new(frames: 10, recorder: record, toggles: [3]))
      other = program { game_loop { clear_screen :white } }

      error = assert_raises(InputRecording::Unreadable) { replay(other, record.path) }
      assert_equal "This recording was made on another version of the game, so it cannot be played.", error.message
    end
  end

  def test_a_match_records_nothing
    device = RecordingDevice.new(frames: 2, recorder: Object.new)
    session = Session.new(game: VBlank::IR::Backends::Ruby.new.live_game(busy_program), network: Object.new)
    session.begin_play(device)

    assert_nil session.input_recorder
  end

  # A recording of two state loads, for the file's own tests.
  private def recording_with_loads(folder)
    record = recorder(folder)
    asks = { 5 => StateRequest.new(action: :save, slot: 1), 9 => StateRequest.new(action: :load, slot: 1),
             13 => StateRequest.new(action: :load, slot: 1) }
    device = RecordingDevice.new(frames: 18, recorder: record, toggles: [2], asks: asks,
                                 slots: StateSlots.new(folder: folder), buttons: { 7 => [:a], 11 => [:a] })
    play(busy_program, device)
    File.binread(record.path)
  end

  def test_a_file_cut_at_any_byte_after_its_first_state_still_reads
    Dir.mktmpdir do |folder|
      whole = recording_with_loads(folder)
      lines = whole.lines
      state_lines = lines.find { |line| line.start_with?("state ") }.split.last.to_i
      first_state_ends = lines.take(lines.index { |line| line.start_with?("state ") } + 1 + state_lines).sum(&:bytesize)

      (first_state_ends..whole.bytesize).each do |size|
        kept = whole.byteslice(0, size).lines.select { |line| line.end_with?("\n") }
        counts = kept.grep(/\A\d+( \d+)+\n/).sum(&:to_i)
        # A count line inside a state block is a line of the state, never a reading.
        read = InputRecording.parse(whole.byteslice(0, size))

        assert_equal size == whole.bytesize, read.complete?, "cut at #{size}"
        assert_equal counts, read.frames, "cut at #{size}"
      end
      assert_raises(InputRecording::Unreadable) { InputRecording.parse(whole.byteslice(0, first_state_ends - 1)) }
    end
  end

  def test_a_file_cut_inside_a_second_state_reads_to_the_line_before_it
    Dir.mktmpdir do |folder|
      whole = recording_with_loads(folder)
      second = whole.index("\nstate ", whole.index("\nstate ") + 1) + 1
      before = InputRecording.parse(whole.byteslice(0, second))
      cut = InputRecording.parse(whole.byteslice(0, second + 40))

      assert_equal before.frames, cut.frames
      assert_equal 1, cut.runs.count(&:state)
      refute_predicate cut, :complete?
    end
  end

  def test_a_file_that_is_not_a_recording_says_so
    error = assert_raises(InputRecording::Unreadable) { InputRecording.parse("scale = 2\n") }
    assert_match(/not a recording/, error.message)
  end

  def test_a_line_that_cannot_be_read_says_the_recording_is_damaged
    Dir.mktmpdir do |folder|
      whole = recording_with_loads(folder)

      error = assert_raises(InputRecording::Unreadable) { InputRecording.parse(whole.sub("\nend\n", "\nrubbish\nend\n")) }
      assert_match(/damaged/, error.message)
    end
  end

  private def refused_as_damaged(bytes)
    error = assert_raises(InputRecording::Unreadable) { InputRecording.parse(bytes) }
    assert_match(/damaged/, error.message)
  end

  HEAD = "vblank-recording 1\ntitle Busy\nmade 2031-01-01 00:00:00\nrate 60 1\n"
  STATE = "state 2\nvblank-state 1\nbuild gba 0\n"

  def test_a_line_that_reads_the_buttons_no_times_is_damage
    refused_as_damaged("#{HEAD}#{STATE}0 8\nend\n")
  end

  def test_a_state_that_runs_past_the_end_of_a_stopped_recording_is_damage
    later = STATE.sub("state 2", "state 40")
    refused_as_damaged("#{HEAD}#{STATE}3 0\n#{later}3 0\nend\n")
    refused_as_damaged("#{HEAD}#{later}3 0\nend\n")
    # One line too long, so the state takes the line that ends the recording.
    refused_as_damaged("#{HEAD}#{STATE}3 0\nstate 4\nvblank-state 1\nbuild gba 0\n3 0\nend\n")
  end

  # A state whose count is wrong by a little takes readings for lines of its own, or never ends.
  def test_a_state_whose_count_takes_other_lines_is_damage
    long = STATE.sub("state 2", "state 3")
    refused_as_damaged("#{HEAD}#{STATE}1 0\n#{long}3 0\n4 0\nend\n")
    refused_as_damaged("#{HEAD}#{long}3 0\n4 0\nend\n")
    refused_as_damaged("#{HEAD}#{STATE}1 0\n#{STATE.sub('state 2', 'state 99')}3 0\n4 0\n3 0\n")
  end

  def test_a_recording_with_windows_line_endings_reads_as_it_is_meant
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      device = RecordingDevice.new(frames: 20, recorder: record, toggles: [3])
      play(busy_program, device)
      File.binwrite(record.path, File.binread(record.path).gsub("\n", "\r\n"))

      assert_predicate InputRecording.read(record.path), :complete?
      assert_same_play(device, replay(busy_program, record.path))
    end
  end

  def test_a_state_that_cannot_be_loaded_says_the_recording_is_damaged
    Dir.mktmpdir do |folder|
      record = recorder(folder)
      play(busy_program, RecordingDevice.new(frames: 10, recorder: record, toggles: [3]))
      whole = File.binread(record.path)
      { "a field's numbers" => [/\t1 /, "\tone "], "its first line" => [/^vblank-state \d+/, "vblank-stat"],
        "its build line" => [/^build .*$/, "build"] }.each do |what, (from, to)|
        File.binwrite(record.path, whole.sub(from, to))
        error = assert_raises(InputRecording::Unreadable, what) { replay(busy_program, record.path) }

        assert_equal "This recording is damaged: the game's state in it cannot be read.", error.message, what
      end
    end
  end

  def test_bytes_that_are_no_text_are_refused_wherever_they_are
    whole = "#{HEAD}#{STATE}clock 2031 1 1 0 0 0\n3 0\nend\n".b
    ["vblank-recording", "title ", "made ", "rate ", "build gba", "clock ", "3 0", "end"].each do |place|
      broken = whole.sub(place.b) { "#{place}\xFF".b }
      assert_raises(InputRecording::Unreadable, "bytes after #{place}") { InputRecording.parse(broken) }
    end
  end

  # A recorder whose file takes +writes+ writes and then has no room.
  class FullDiskRecorder < InputRecorder
    Full = Struct.new(:file, :writes) do
      def write(text)
        raise Errno::ENOSPC if (self.writes -= 1).negative?

        file.write(text)
      end

      def close = file.close
    end

    def initialize(writes:, **options)
      super(**options)
      @writes = writes
    end

    private

    def create_file(path) = Full.new(super, @writes)
  end

  def test_a_full_disk_stops_the_recording_with_a_notice_and_the_game_plays_on
    Dir.mktmpdir do |folder|
      notices = []
      record = FullDiskRecorder.new(writes: 4, folder: folder, title: "Busy", on_notice: ->(words) { notices << words })
      device = RecordingDevice.new(frames: 200, recorder: record, toggles: [3])
      play(busy_program, device)

      assert_equal 200, device.pictures.size
      refute_predicate record, :recording?
      assert_equal 1, notices.size
      assert_match(/The recording stopped/, notices.first)
      assert_operator InputRecording.read(record.path).frames, :>, 0
    end
  end

  def test_a_recording_that_cannot_start_leaves_no_file
    Dir.mktmpdir do |folder|
      notices = []
      record = FullDiskRecorder.new(writes: 0, folder: folder, title: "Busy", on_notice: ->(words) { notices << words })
      play(busy_program, RecordingDevice.new(frames: 10, recorder: record, toggles: [3]))

      assert_match(/The recording cannot start/, notices.first)
      assert_empty Dir.children(folder)
      assert_nil record.path
    end
  end

  # A recorder that finds another's file where it is about to make its own, and then fails.
  class BeatenRecorder < InputRecorder
    private

    def create_file(path)
      File.write(path, "another's")
      raise Errno::EMFILE
    end
  end

  def test_a_recording_that_cannot_start_deletes_no_file_it_did_not_make
    Dir.mktmpdir do |folder|
      record = BeatenRecorder.new(folder: folder, title: "Busy")
      play(busy_program, RecordingDevice.new(frames: 10, recorder: record, toggles: [3]))

      assert_equal(["another's"], Dir.children(folder).map { |name| File.read(File.join(folder, name)) })
    end
  end

  class RefusedRecorder < InputRecorder
    private def create_file(_path) = raise(Errno::EACCES, "rb_sysopen")
  end

  def test_a_folder_that_cannot_be_written_is_named_in_plain_words
    Dir.mktmpdir do |folder|
      notices = []
      record = RefusedRecorder.new(folder: folder, title: "Busy", on_notice: ->(words) { notices << words })
      play(busy_program, RecordingDevice.new(frames: 10, recorder: record, toggles: [3]))

      assert_equal ["The recording cannot start. You are not allowed to write in the folder #{folder}."], notices
    end
  end

  def test_a_file_where_a_folder_is_wanted_is_said_without_rubys_words
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "taken"), "")
      inside = File.join(folder, "taken", "recordings")
      notices = []
      record = InputRecorder.new(folder: inside, title: "Busy", on_notice: ->(words) { notices << words })
      play(busy_program, RecordingDevice.new(frames: 10, recorder: record, toggles: [3]))

      assert_equal ["The recording cannot start. A file is in the way of the folder #{inside}."], notices

      error = assert_raises(StateSlots::CannotWrite) { StateSlots.new(folder: File.join(folder, "taken")).write(1, "x") }
      assert_equal "The state cannot be written. A file is in the way of the folder #{File.join(folder, 'taken')}.", error.message
    end
  end

  # Windows says a path through a file is not there, where other systems say it is no folder.
  def test_a_folder_said_to_be_missing_because_a_file_is_in_the_way_is_said_so
    Dir.mktmpdir do |folder|
      taken = File.join(folder, "taken")
      File.write(taken, "")

      [taken, File.join(taken, "recordings"), File.join(taken, "a", "b")].each do |inside|
        assert_equal "A file is in the way of the folder #{inside}.",
                     VBlank::Live::WriteFailure.sentence(Errno::ENOENT.new, inside)
      end
      missing = File.join(folder, "missing", "recordings")
      assert_equal "The folder #{missing} is not there.", VBlank::Live::WriteFailure.sentence(Errno::ENOENT.new, missing)
    end
  end

  # The child records the way a window does, says so, and waits to be killed.
  CHILD = <<~'RUBY'
    require "vblank/live"
    recorder = VBlank::Live::InputRecorder.new(folder: ARGV[0], title: "Killed")
    recorder.begin_play(Rational(1, 60))
    recorder.toggle
    recorder.boundary(state_loaded: false) { "vblank-state 1\nbuild gba 0\n" }
    500.times { |pass| recorder.read([pass / 7], nil) }
    $stdout.puts recorder.path
    $stdout.flush
    sleep
  RUBY

  def test_a_process_killed_part_way_leaves_a_recording_that_reads
    Dir.mktmpdir do |folder|
      script = File.join(folder, "child.rb")
      File.write(script, CHILD)
      IO.popen([PROGRAM_ENVIRONMENT, RUBY, "-I", VBlank.root.join("lib").to_s, script, folder]) do |child|
        path = child.gets.chomp
        Process.kill(:KILL, child.pid)
        read = InputRecording.read(path)

        refute_predicate read, :complete?
        assert_operator read.frames, :>=, 500 - InputRecorder::FLUSH_AFTER_READINGS
      end
    end
  end

  # The window's own process and a written-out script load these files alone.
  def test_the_recording_files_need_nothing_a_script_does_not_carry
    parts = VBlank::IR::Backends::Ruby::SCRIPT_PARTS.flat_map { |part| ["-r", VBlank.root.join("lib", part).to_s] }
    code = "r = VBlank::Live::InputRecorder.new(folder: ARGV[0], title: 'x'); r.begin_play(Rational(1, 60)); r.toggle; " \
           "r.boundary(state_loaded: false) { \"s\\n\" }; r.read([1], Time.now); r.end_play; " \
           "VBlank::Live::InputReplay; print VBlank::Live::InputRecording.read(r.path).frames"
    Dir.mktmpdir do |folder|
      assert_equal "1", IO.popen([PROGRAM_ENVIRONMENT, RUBY, *parts, "-e", code, folder], err: %i[child out], &:read)
    end
  end
end
