# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "tmpdir"
require "rbconfig"
require "json"
require "open3"
require "stringio"
require "ractor_workers"
require "shell_tests"

# A recording made into an MP4 (Live::RecordingVideo): the video holds the pictures and the sound of
# the replay, at the console's own frame rate, and nothing is left behind when it is not made.
class TestRecordingVideo < Minitest::Test
  # The game is built as Ruby and its source evaluated here, which sets constants the whole process
  # shares, and ffmpeg is run.
  runs_on_the_main_ractor!
  include ShellTests
  include RactorWorkers

  Session = VBlank::Live::Session
  Headless = VBlank::Live::Headless
  InputRecorder = VBlank::Live::InputRecorder
  InputRecording = VBlank::Live::InputRecording
  InputReplay = VBlank::Live::InputReplay
  RecordingVideo = VBlank::Live::RecordingVideo
  VideoJob = VBlank::Live::VideoJob
  StateSlots = VBlank::Live::StateSlots
  StateRequest = VBlank::Live::WindowMenu::StateRequest

  # A device with no screen that records from the picture +from+ on (1 is the first), and asks for
  # states on the boundaries +asks+ names.
  class RecordingDevice < Headless
    attr_reader :input_recorder

    def initialize(recorder:, from: 1, asks: {}, slots: nil, **options)
      super(**options)
      @input_recorder = recorder
      @from = from
      @asks = asks
      @slots = slots
      @boundaries = 0
    end

    def show(pixels, width, height)
      super
      input_recorder.toggle if pictures.size == @from
    end

    def take_state_request = @asks[(@boundaries += 1)]
    def state_saved(slot, text) = @slots.write(slot, text)
    def state_to_load(slot) = @slots.read(slot)
    def state_loaded(_slot) = nil
    def state_refused(words) = raise(words)
  end

  private def ffmpeg
    @ffmpeg ||= RecordingVideo.find_ffmpeg
  rescue RecordingVideo::Failed => e
    skip_for_machine e.message
  end

  private def program(console: :gba, &game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  # A square that moves and changes colour each pass, another moved by A, and a note now and then.
  private def moving_program(console: :gba, color: :red)
    program(console: console) do
      n = 0
      held_count = 0
      game_loop do
        clear_screen :black
        n += 1
        held_count += 1 if held(:a)
        beep :blip if n % 7 == 0
        draw_rect_at n % 20 * 8, 16, 16, 16, color if n % 2 == 0
        draw_rect_at n % 20 * 8, 16, 16, 16, :green if n % 2 == 1
        draw_rect_at held_count % 20 * 8, 64, 16, 16, :white
      end
    end
  end

  private def live_game(program) = VBlank::IR::Backends::Ruby.new.live_game(program)

  # Plays +program+ on a recording device and gives back the recording's path.
  private def record(program, folder, frames:, **options)
    recorder = InputRecorder.new(folder: folder, title: "Moving")
    device = RecordingDevice.new(frames: frames, recorder: recorder, **options)
    Session.new(game: live_game(program)).play(device)
    recorder.path
  end

  private def replayed(program, path)
    pictures = []
    InputReplay.new(InputRecording.read(path)).play(live_game(program)) { |pixels, _left, _right| pictures << pixels.dup }
    pictures
  end

  private def make(program, path, out: RecordingVideo.video_path(path), tool: ffmpeg, **options, &progress)
    RecordingVideo.new(path, out: out, ffmpeg: tool).make(live_game(program), **options, &progress)
  end

  private def probe(path)
    json, status = Open3.capture2("ffprobe", "-v", "error", "-count_frames", "-show_entries",
                                  "stream=codec_name,codec_type,width,height,r_frame_rate,avg_frame_rate,nb_read_frames",
                                  "-of", "json", path)
    assert status.success?, "ffprobe read #{path}"
    JSON.parse(json).fetch("streams").to_h { |stream| [stream["codec_type"], stream] }
  end

  private def decoded(path, *arguments)
    raw, status = Open3.capture2("ffmpeg", "-v", "error", "-i", path, *arguments, "-", binmode: true)
    assert status.success?, "ffmpeg decoded #{path}"
    raw
  end

  # The samples of the video's sound, one speaker's, at 48000 a second.
  private def heard_samples(path) = decoded(path, "-map", "0:a", "-f", "s16le", "-ac", "1", "-ar", "48000").unpack("s<*")

  private def eight_bit(level) = (level << 3) | (level >> 2)

  # The video's frames are the replay's pictures, each pixel +scale+ times across and down: every
  # pixel is read at the middle of its square.
  private def assert_frames_of(pictures, video, width:, height:, scale:)
    raw = decoded(video, "-map", "0:v", "-f", "rawvideo", "-pix_fmt", "rgb24")
    size = width * scale * height * scale * 3
    assert_equal pictures.size * size, raw.bytesize, "a decoded frame for each recorded one"
    pictures.each_with_index do |pixels, frame|
      wrong = (0...height).step(4).sum do |y|
        (0...width).step(4).count do |x|
          colour = pixels[(y * width) + x]
          at = (frame * size) + (((((y * scale) + (scale / 2)) * width * scale) + (x * scale) + (scale / 2)) * 3)
          3.times.any? { |part| (raw.getbyte(at + part) - eight_bit((colour >> (5 * part)) & 31)).abs > 24 }
        end
      end
      assert_equal 0, wrong, "pixels of frame #{frame} that are not the replay's"
    end
  end

  private def assert_nothing_made(folder, path, before)
    assert_equal [File.basename(path)], Dir.children(folder), "no video and no part of one"
    assert_equal before, File.binread(path), "the recording is as it was"
  end

  def test_the_video_is_beside_its_recording
    assert_equal "/x/2031-05-17 08-00-00.mp4", RecordingVideo.video_path("/x/2031-05-17 08-00-00.recording")
    assert_equal "/x/a.b.mp4", RecordingVideo.video_path("/x/a.b.recording")
  end

  def test_a_video_has_the_recordings_frames_rate_and_pictures
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 40, buttons: { 5 => [:a], 6 => [:a], 20 => [:a] })
      recording = InputRecording.read(path)
      counted = []

      video = make(game, path) { |done, total| counted << [done, total] }

      assert_equal RecordingVideo.video_path(path), video
      streams = probe(video)
      assert_equal "h264", streams["video"]["codec_name"]
      assert_equal "aac", streams["audio"]["codec_name"]
      assert_equal [1200, 800], streams["video"].values_at("width", "height")
      assert_equal Rational(262_144, 4389), Rational(streams["video"]["r_frame_rate"])
      assert_equal Rational(262_144, 4389), Rational(streams["video"]["avg_frame_rate"])
      assert_equal recording.frames, Integer(streams["video"]["nb_read_frames"])
      assert_frames_of(replayed(game, path), video, width: 240, height: 160, scale: 5)
      assert_equal [recording.frames, recording.frames], counted.last
      assert_equal (1..recording.frames).to_a, counted.map(&:first)
      assert_equal [File.basename(path), File.basename(video)].sort, Dir.children(folder).sort
    end
  end

  def test_a_console_with_another_rate_and_size
    Dir.mktmpdir do |folder|
      game = moving_program(console: :genesis)
      path = record(game, folder, frames: 20)

      video = make(game, path)

      streams = probe(video)
      assert_equal [1280, 896], streams["video"].values_at("width", "height")
      assert_equal InputRecording.read(path).frame_rate, Rational(streams["video"]["r_frame_rate"])
      refute_equal Rational(262_144, 4389), Rational(streams["video"]["r_frame_rate"])
      assert_equal InputRecording.read(path).frames, Integer(streams["video"]["nb_read_frames"])
      assert_frames_of(replayed(game, path), video, width: 320, height: 224, scale: 4)
    end
  end

  # Half a minute, so a sound rate or a frame rate a little wrong has come to several frames.
  def test_the_sound_is_still_in_step_at_the_end_of_a_long_recording
    late = 1750
    game = program do
      n = 0
      game_loop do
        n += 1
        beep 440, decay: :none if n == late
        clear_screen(:red) if n % 2 == 1
        clear_screen(:blue) if n % 2 == 0
      end
    end
    Dir.mktmpdir do |folder|
      path = record(game, folder, frames: 1800)
      frames = InputRecording.read(path).frames
      first_heard = nil
      at = 0
      InputReplay.new(InputRecording.read(path)).play(live_game(game)) do |_pixels, left, _right|
        first_heard ||= at if left.any? { |sample| sample != 0 }
        at += 1
      end

      samples = heard_samples(make(game, path))

      frame_samples = 48_000 / Rational(262_144, 4389)
      # The replay hands over whole samples, so the sound is out by less than one, and the file
      # keeps its length exactly. Where the note starts was measured to the sample too; a
      # millisecond allows another encoder to soften a sharp edge, and half a frame (400 samples)
      # still fails.
      assert_in_delta frames * frame_samples, samples.size, 1, "as much sound as picture"
      loud = samples.map(&:abs).max / 4
      assert_operator loud, :>, 100, "the note is heard"
      assert_in_delta first_heard * frame_samples, samples.index { |sample| sample.abs > loud }, 48,
                      "the note starts with its picture"
    end
  end

  def test_a_state_loaded_and_a_held_up_frame_are_in_the_video
    held_up = program do
      n = 0
      slow = timer :slow, per_second: 7
      slow.on_tick { wait_vblank }
      game_loop do
        clear_screen :black
        n += 1
        draw_rect_at n % 20 * 8, 16, 16, 16, :red
      end
    end
    Dir.mktmpdir do |folder|
      Dir.mktmpdir do |states|
        asks = { 6 => StateRequest.new(action: :save, slot: 1), 25 => StateRequest.new(action: :load, slot: 1) }
        path = record(held_up, folder, frames: 40, asks: asks, slots: StateSlots.new(folder: states))
        assert_equal 2, File.readlines(path).count { |line| line.start_with?("state ") }

        video = make(held_up, path)

        assert_equal InputRecording.read(path).frames, Integer(probe(video)["video"]["nb_read_frames"])
        assert_frames_of(replayed(held_up, path), video, width: 240, height: 160, scale: 5)
      end
    end
  end

  def test_fast_forward_comes_out_at_the_consoles_speed
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 60, fast_forward: (10..30).to_a, fast_forward_speed: 4)
      frames = InputRecording.read(path).frames

      video = make(game, path)

      assert_equal frames, Integer(probe(video)["video"]["nb_read_frames"])
      assert_equal Rational(262_144, 4389), Rational(probe(video)["video"]["r_frame_rate"])
      assert_in_delta frames * 48_000 * 4389 / 262_144r, heard_samples(video).size, 1
    end
  end

  def test_a_recording_cut_short_makes_a_video_up_to_the_cut
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 30, buttons: (1..30).select(&:odd?).to_h { |pass| [pass, [:a]] })
      lines = File.readlines(path)
      File.binwrite(path, "#{lines[0...-6].join}3 ")
      recording = InputRecording.read(path)
      assert_operator recording.frames, :<, 29

      video = make(game, path)

      assert_equal recording.frames, Integer(probe(video)["video"]["nb_read_frames"])
    end
  end

  def test_a_cancel_half_way_leaves_no_video
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 40)
      before = File.binread(path)
      done = 0

      assert_raises(RecordingVideo::Cancelled) do
        make(game, path, cancelled: -> { done >= 20 }) { |count, _total| done = count }
      end

      assert_equal 20, done, "it stopped where it was cancelled"
      assert_nothing_made(folder, path, before)
    end
  end

  def test_a_video_that_is_there_already_is_not_written_over
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 10)
      File.write(RecordingVideo.video_path(path), "mine")

      error = assert_raises(RecordingVideo::Failed) { make(game, path) }

      assert_match(/There is a video at .*already/, error.message)
      assert_equal "mine", File.read(RecordingVideo.video_path(path))
    end
  end

  def test_a_recording_of_another_version_makes_no_video
    Dir.mktmpdir do |folder|
      path = record(moving_program, folder, frames: 10)
      before = File.binread(path)

      error = assert_raises(InputRecording::Unreadable) { make(moving_program(color: :blue), path) }

      assert_match(/another version of the game/, error.message)
      assert_nothing_made(folder, path, before)
    end
  end

  def test_with_no_ffmpeg_it_says_how_to_install_it
    error = assert_raises(RecordingVideo::Failed) { RecordingVideo.find_ffmpeg("", folders: []) }

    assert_match(/does not have ffmpeg, which makes the video\./, error.message)
    assert_match(/To install ffmpeg/, error.message)
  end

  def test_ffmpeg_is_found_in_the_usual_folders_beyond_the_path
    skip_for_machine "a shell script stands in for ffmpeg, which Windows cannot run" if Gem.win_platform?

    Dir.mktmpdir do |folder|
      tool = stand_in(folder, "echo ffmpeg version 0")

      assert_equal tool, RecordingVideo.find_ffmpeg("", folders: [folder])
    end
  end

  # An executable that answers its version as ffmpeg does, and otherwise runs +script+.
  private def stand_in(folder, script)
    path = File.join(folder, "ffmpeg")
    File.write(path, "#!/bin/sh\nif [ \"$1\" = -version ]; then echo ffmpeg version 0; exit 0; fi\n#{script}\n")
    File.chmod(0o755, path)
    path
  end

  private def failed_make(script)
    skip_for_machine "a shell script stands in for ffmpeg, which Windows cannot run" if Gem.win_platform?

    Dir.mktmpdir do |folder|
      Dir.mktmpdir do |tools|
        game = moving_program
        path = record(game, folder, frames: 40)
        before = File.binread(path)

        error = assert_raises(RecordingVideo::Failed) { make(game, path, tool: stand_in(tools, script)) }

        assert_nothing_made(folder, path, before)
        [error.message, folder]
      end
    end
  end

  def test_an_ffmpeg_that_fails_part_way_leaves_no_video_and_gives_its_words
    words, = failed_make("head -c 200000 > /dev/null\necho 'Something broke inside' >&2\nexit 1")

    assert_match(/ffmpeg could not make the video/, words)
    assert_match(/Something broke inside/, words)
  end

  def test_an_ffmpeg_that_fails_as_it_joins_leaves_no_video
    words, = failed_make("case \"$*\" in *rawvideo*) cat > /dev/null; exit 0;; esac\necho 'No join' >&2\nexit 1")

    assert_match(/No join/, words)
  end

  def test_a_full_disk_under_ffmpeg_is_said_in_plain_words
    words, folder = failed_make("echo 'av_interleaved_write_frame(): No space left on device' >&2\nexit 1")

    assert_equal "The video was not made. There is no room left on the disk of the folder #{folder}.", words
  end

  # The sound is written by this program, not by ffmpeg.
  class FullDiskVideo < RecordingVideo
    private def open_sound(_path)
      full = Object.new
      def full.write(*) = raise(Errno::ENOSPC)
      def full.close = nil
      full
    end
  end

  def test_a_full_disk_under_the_sound_is_said_in_plain_words
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 10)
      before = File.binread(path)

      error = assert_raises(RecordingVideo::Failed) do
        FullDiskVideo.new(path, out: RecordingVideo.video_path(path), ffmpeg: ffmpeg).make(live_game(game))
      end

      assert_equal "The video was not made. There is no room left on the disk of the folder #{folder}.", error.message
      assert_nothing_made(folder, path, before)
    end
  end

  private def game_source(program) = VBlank::IR::Backends::Ruby.new.live_source(program)

  def test_a_job_makes_the_video_in_a_process_of_its_own_and_one_at_a_time
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 40)
      out = RecordingVideo.video_path(path)
      made = game_source(game)

      job = VideoJob.start(path, source: made, out: out, ffmpeg: ffmpeg)
      error = assert_raises(RecordingVideo::Failed) do
        VideoJob.start(path, source: made, out: File.join(folder, "two.mp4"), ffmpeg: ffmpeg)
      end
      outcome = job.wait

      assert_match(/A video is being made already/, error.message)
      assert_equal :done, outcome.state, outcome.words
      assert_predicate job, :finished?
      assert_equal InputRecording.read(path).frames, job.frames_done
      assert_equal InputRecording.read(path).frames, job.frames
      assert_equal InputRecording.read(path).frames, Integer(probe(out)["video"]["nb_read_frames"])
    end
  end

  def test_a_job_can_be_cancelled_and_tells_why_one_failed
    Dir.mktmpdir do |folder|
      game = moving_program
      path = record(game, folder, frames: 600)
      before = File.binread(path)
      made = game_source(game)

      job = VideoJob.start(path, source: made, out: RecordingVideo.video_path(path), ffmpeg: ffmpeg)
      job.cancel
      outcome = job.wait

      assert_equal :cancelled, outcome.state, outcome.words
      assert_nothing_made(folder, path, before)

      other = game_source(moving_program(color: :blue))
      outcome = VideoJob.start(path, source: other, out: RecordingVideo.video_path(path), ffmpeg: ffmpeg).wait

      assert_equal :failed, outcome.state
      assert_match(/another version of the game/, outcome.words)
      assert_nothing_made(folder, path, before)
    end
  end

  # An executable standing in for ffmpeg: `pictures` runs where it is piped the frames, `join` where
  # it puts the sound with them. In both, $out is the file it was asked to write.
  private def stages(folder, pictures: "cat > /dev/null; echo p > \"$out\"", join: "echo v > \"$out\"")
    skip_for_machine "a shell script stands in for ffmpeg, which Windows cannot run" if Gem.win_platform?

    stand_in(folder, "for out; do :; done\ncase \"$*\" in\n*rawvideo*) #{pictures} ;;\n*) #{join} ;;\nesac")
  end

  private def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  # A recording of the moving game, a folder for stand-ins and the recording's bytes.
  private def with_recording(frames: 20)
    Dir.mktmpdir do |folder|
      Dir.mktmpdir do |tools|
        game = moving_program
        path = record(game, folder, frames: frames)
        yield game, path, folder, tools
      end
    end
  end

  def test_a_cancel_while_ffmpeg_joins_stops_it
    with_recording do |game, path, folder, tools|
      marker = File.join(tools, "joining")
      tool = stages(tools, join: "echo $$ > #{marker}; sleep 3; echo v > \"$out\"")
      before = File.binread(path)

      assert_raises(RecordingVideo::Cancelled) do
        make(game, path, tool: tool, cancelled: -> { File.size?(marker) })
      end

      refute alive?(File.read(marker).to_i), "ffmpeg was stopped"
      assert_nothing_made(folder, path, before)
    end
  end

  def test_a_cancel_kills_the_ffmpeg_that_reads_the_pictures
    with_recording do |game, path, _folder, tools|
      survived = File.join(tools, "survived")
      tool = stages(tools, pictures: "cat > /dev/null; sleep 1; echo x > #{survived}")
      done = 0

      assert_raises(RecordingVideo::Cancelled) do
        make(game, path, tool: tool, cancelled: -> { done >= 5 }) { |count, _total| done = count }
      end

      refute_path_exists survived, "ffmpeg ran on after the cancel"
    end
  end

  # Ctrl-C in a terminal reaches every program in the terminal's group.
  def test_ffmpeg_is_not_in_the_terminals_process_group
    with_recording do |game, path, _folder, tools|
      groups = File.join(tools, "groups")
      note = "ps -o pgid= -p $$ >> #{groups}"
      tool = stages(tools, pictures: "#{note}; cat > /dev/null; echo p > \"$out\"", join: "#{note}; echo v > \"$out\"")

      make(game, path, tool: tool)

      recorded = File.readlines(groups).map(&:to_i)
      assert_equal 2, recorded.size
      refute_includes recorded, Process.getpgrp
    end
  end

  # ffmpeg's words can hold a file's name, whatever bytes it has.
  def test_words_from_ffmpeg_that_are_not_text_are_still_shown
    words, = failed_make("cat > /dev/null; printf 'bad \\377 name\\n' >&2; exit 1")

    assert_predicate words, :valid_encoding?
    assert_match(/bad . name/, words)
  end

  def test_an_ffmpeg_that_is_gone_once_found_is_named
    with_recording do |game, path, folder, tools|
      before = File.binread(path)

      error = assert_raises(RecordingVideo::Failed) { make(game, path, tool: File.join(tools, "ffmpeg")) }

      assert_match(/ffmpeg could not be started/, error.message)
      assert_nothing_made(folder, path, before)
    end
  end

  # On Windows a write to a program that has ended can raise EINVAL.
  class EndedOnWindows < RecordingVideo
    private def open_picture_pipe(...)
      pipe = super
      def pipe.write(*) = raise(Errno::EINVAL)
      pipe
    end
  end

  def test_a_write_to_an_ffmpeg_that_ended_on_windows_gives_its_words
    with_recording do |game, path, _folder, tools|
      tool = stages(tools, pictures: "echo 'No encoder' >&2; exit 1")

      error = assert_raises(RecordingVideo::Failed) do
        EndedOnWindows.new(path, out: RecordingVideo.video_path(path), ffmpeg: tool).make(live_game(game))
      end

      assert_match(/No encoder/, error.message)
    end
  end

  def test_the_folders_made_for_a_video_go_when_it_is_not_made
    with_recording do |game, path, folder, tools|
      kept = File.join(folder, "kept")
      Dir.mkdir(kept)
      out = File.join(kept, "a", "b", "video.mp4")

      assert_raises(RecordingVideo::Failed) { make(game, path, out: out, tool: stages(tools, join: "exit 1")) }
      assert_equal [], Dir.children(kept)

      assert_raises(RecordingVideo::Cancelled) do
        make(game, path, out: out, tool: stages(tools), cancelled: -> { true })
      end
      assert_equal [], Dir.children(kept)
    end
  end

  def test_an_ffmpeg_too_old_for_the_video_is_refused_with_how_to_update
    skip_for_machine "a shell script stands in for ffmpeg, which Windows cannot run" if Gem.win_platform?

    Dir.mktmpdir do |folder|
      answering = lambda do |version|
        path = File.join(folder, "ffmpeg")
        File.write(path, "#!/bin/sh\necho 'ffmpeg version #{version} Copyright'\n")
        File.chmod(0o755, path)
        RecordingVideo.find_ffmpeg("", folders: [folder])
      end

      ["4.4.2-0ubuntu0.22.04.1", "n5.0.3", "5.0"].each do |version|
        error = assert_raises(RecordingVideo::Failed, version) { answering.call(version) }
        assert_match(/needs ffmpeg 5\.1 or later\. To update it/, error.message)
      end
      ["5.1", "n6.1.1", "9.0.1", "N-110000-g1234abc", "2024-01-01-git-abc"].each do |version|
        assert_equal File.join(folder, "ffmpeg"), answering.call(version), version
      end
    end
  end

  # What a video holds as it is, brightness and two colour differences, with nothing converted.
  private def planes(video, width, height)
    size = width * height
    decoded(video, "-map", "0:v", "-f", "rawvideo", "-pix_fmt", "yuv420p").bytes.each_slice(size * 3 / 2).map do |frame|
      [frame[0, size], frame[size, size / 4], frame[size + (size / 4), size / 4]]
    end
  end

  # A colour of the console's as BT.709 writes it for video: brightness, then the two differences.
  private def bt709(colour)
    red, green, blue = 3.times.map { |part| eight_bit((colour >> (5 * part)) & 31) }
    luma = (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
    [16 + (219 * luma / 255), 128 + (224 * (blue - luma) / (1.8556 * 255)), 128 + (224 * (red - luma) / (1.5748 * 255))]
  end

  def test_the_colours_are_written_as_bt709_and_the_pixels_are_square_to_their_edges
    with_recording(frames: 4) do |game, path, _folder, _tools|
      video = make(game, path)
      pictures = replayed(game, path)

      planes(video, 1200, 800).zip(pictures).each do |(luma, blue, red), pixels|
        wrong = 0
        160.times do |y|
          240.times do |x|
            expected = bt709(pixels[(y * 240) + x]).first
            [0, 4].product([0, 4]).each do |down, across|
              wrong += 1 if (luma[(((y * 5) + down) * 1200) + (x * 5) + across] - expected).abs > 20
            end
          end
        end
        assert_equal 0, wrong, "corners of the squares that are not their pixel's brightness"

        # The middle of each solid square the game draws.
        [[pixels.index(pixels.max_by { |colour| colour & 31 }), 8], [(64 * 240) + pixels[64 * 240, 240].index(0x7FFF), 8]]
          .each do |at, half|
            y, x = at.divmod(240)
            _, expected_blue, expected_red = bt709(pixels[at])
            middle = ((((y + half) * 5) / 2) * 600) + (((x + half) * 5) / 2)
            assert_in_delta expected_blue, blue[middle], 3
            assert_in_delta expected_red, red[middle], 3
          end
      end
    end
  end

  # How loud each speaker is over the seconds +span+, of samples at 48000 a second.
  private def loudness(left, right, span)
    [left, right].map { |speaker| speaker[(span.begin * 48_000).to_i...(span.end * 48_000).to_i].sum(&:abs) }
  end

  def test_each_speaker_keeps_its_own_sound
    panned = program do
      song :turns do
        tempo 120
        voice(:lead) { |v| v.pan :left; v.note :C5, :quarter; v.rest :quarter }
        voice(:harmony) { |v| v.pan :right; v.rest :quarter; v.note :E4, :quarter }
      end
      game_loop { play_song :turns }
    end
    Dir.mktmpdir do |folder|
      path = record(panned, folder, frames: 60)

      samples = decoded(make(panned, path), "-map", "0:a", "-f", "s16le", "-ac", "2", "-ar", "48000").unpack("s<*")

      left, right = samples.each_slice(2).to_a.transpose
      first_left, first_right = loudness(left, right, 0.1..0.4)
      second_left, second_right = loudness(left, right, 0.6..0.9)
      assert_operator first_left, :>, first_right * 10, "the left part is on the left"
      assert_operator second_right, :>, second_left * 10, "the right part is on the right"
    end
  end

  # A job's process is in a group of its own, so Ctrl-C in a terminal does not reach it.
  def test_a_job_runs_in_a_process_group_of_its_own
    skip_for_machine "Windows has no process groups" if Gem.win_platform?

    with_recording do |game, path, _folder, tools|
      job = VideoJob.start(path, source: game_source(game), out: RecordingVideo.video_path(path),
                                 ffmpeg: stages(tools, join: "exec sleep 5 > /dev/null 2>&1"))

      refute_equal Process.getpgrp, Process.getpgid(job.pid)
    ensure
      job&.stop
    end
  end

  # What ffmpeg, or a game, prints on standard output is not taken for what the process tells.
  def test_what_is_printed_in_the_making_is_not_taken_for_the_processes_words
    with_recording do |game, path, _folder, tools|
      tool = stages(tools, join: "echo progress 7777 7777; echo v > \"$out\"")

      job = VideoJob.start(path, source: game_source(game), out: RecordingVideo.video_path(path), ffmpeg: tool)
      outcome = job.wait

      assert_equal :done, outcome.state, outcome.words
      assert_equal InputRecording.read(path).frames, job.frames_done
    end
  end

  # A line the game prints as its process ends would be read as how the video ended.
  def test_what_the_game_prints_is_not_taken_for_how_the_video_ended
    with_recording do |game, path, _folder, tools|
      source = "#{game_source(game)}\nat_exit { puts 'failed \"printed by the game\"' }\n"

      outcome = VideoJob.start(path, source: source, out: RecordingVideo.video_path(path),
                                     ffmpeg: stages(tools)).wait

      assert_equal :done, outcome.state, outcome.words
    end
  end

  def test_a_killed_workers_folder_is_removed_by_its_job
    with_recording do |game, path, folder, tools|
      marker = File.join(tools, "joining")
      tool = stages(tools, join: "echo $$ > #{marker}; exec sleep 1 > /dev/null 2>&1")
      job = VideoJob.start(path, source: game_source(game), out: RecordingVideo.video_path(path), ffmpeg: tool)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60 # only catches a hang
      sleep 0.01 until File.size?(marker) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      Process.kill(:KILL, job.pid)
      outcome = job.wait

      assert_equal :failed, outcome.state
      assert_equal [File.basename(path)], Dir.children(folder)
    end
  end

  # The worker asks whether its input is closed without ever waiting in a read, which on Windows
  # would hold up starting ffmpeg.
  def test_the_worker_looks_at_its_input_without_waiting
    input, held = IO.pipe

    refute VBlank::Live::VideoWorker.input_closed?(input)
    held.close

    assert VBlank::Live::VideoWorker.input_closed?(input)
  ensure
    input&.close
    held&.close unless held&.closed?
  end

  # --- a program that ends while its video is being made ---

  # Makes a video in a job and, once ffmpeg is joining, ends in the way +ending+ names.
  ENDING_SCRIPT = <<~RUBY
    require "vblank"
    require "vblank/live"
    require "stringio"
    game_file, recording, ffmpeg, marker, ending = ARGV
    load game_file
    program = VBlank.registered_games.last.checked_program(err: StringIO.new, console: :gba)
    source = VBlank::IR::Backends::Ruby.new.live_source(program)
    job = VBlank::Live::VideoJob.start(recording, source: source,
                                                  out: VBlank::Live::RecordingVideo.video_path(recording), ffmpeg: ffmpeg)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60 # only catches a hang
    until File.size?(marker)
      abort "ffmpeg never began to join" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
    if ending == "maker_too" # the process making the video killed first, then this one
      Process.kill("KILL", job.pid)
      ending = "KILL"
    end
    unless ending == "exit"
      Process.kill(ending, Process.pid)
      sleep 30
    end
  RUBY

  private def with_game_recording
    Dir.mktmpdir do |folder|
      Dir.mktmpdir do |tools|
        game_file = File.join(tools, "filmed.rb")
        File.write(game_file, GAME_FILE)
        VBlank.forget_registered_games!
        load game_file
        built = VBlank.registered_games.last.checked_program(err: StringIO.new, console: :gba)
        yield built, record(built, folder, frames: 20), folder, tools, game_file
      end
    end
  end

  # Runs the script until its program has ended. Gives the pid of the ffmpeg it left joining, which
  # would go on for minutes by itself and holds none of the script's output.
  private def end_while_joining(ending, path, tools, game_file)
    marker = File.join(tools, "joining-#{ending}")
    tool = stages(tools, join: "echo $$ > #{marker}; exec sleep 300 > /dev/null 2>&1")
    script = File.join(tools, "ending.rb")
    File.write(script, ENDING_SCRIPT)
    log = File.join(tools, "ending.log")
    Process.wait(Process.spawn(VBlank::IR::Backends::Ruby::PROGRAM_ENVIRONMENT, RbConfig.ruby, "-I",
                               VBlank.root.join("lib").to_s, script, game_file, path, tool, marker, ending,
                               %i[out err] => log))
    assert_path_exists marker, File.read(log)
    File.read(marker).to_i
  end

  # Whether process +pid+ ends within a few seconds, which one that is not stopped does not.
  private def ends_soon?(pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    sleep 0.02 while alive?(pid) && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
    !alive?(pid)
  end

  private def stop_left(pid)
    Process.kill(:KILL, pid) if pid && alive?(pid)
  end

  def test_a_program_that_ends_stops_ffmpeg_and_removes_its_part_of_a_video
    with_game_recording do |_built, path, folder, tools, game_file|
      before = File.binread(path)
      %w[exit TERM HUP].each do |ending|
        pid = end_while_joining(ending, path, tools, game_file)

        assert ends_soon?(pid), "ffmpeg runs on after #{ending}"
        assert_nothing_made(folder, path, before)
      ensure
        stop_left(pid)
      end
    end
  end

  def test_a_killed_program_leaves_no_ffmpeg_and_no_part_of_a_video
    with_game_recording do |_built, path, folder, tools, game_file|
      before = File.binread(path)

      pid = end_while_joining("KILL", path, tools, game_file)

      assert ends_soon?(pid), "ffmpeg runs on after the program was killed"
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
      sleep 0.02 while Dir.children(folder).size > 1 && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      assert_nothing_made(folder, path, before)
    ensure
      stop_left(pid)
    end
  end

  def test_what_a_killed_program_left_is_removed_by_the_next_video_of_that_recording
    with_game_recording do |built, path, folder, tools, game_file|
      not_ours = File.join(folder, "mine.writing")
      another = File.join(folder, "another.mp4.writing")
      [not_ours, another].each { |made| Dir.mkdir(made) }
      File.write(File.join(another, "lock"), "vblank video of /somewhere/else.recording")
      pid = end_while_joining("maker_too", path, tools, game_file)
      assert alive?(pid), "the ffmpeg of a killed maker goes on until the test stops it"
      left = Dir.children(folder).grep(/filmed|\d.*\.writing\z/).grep(/\.writing\z/) - ["another.mp4.writing"]
      assert_equal 1, left.size, "the killed program left its folder"
      out = File.join(folder, "next.mp4")

      make(built, path, out: out)

      assert_path_exists File.join(folder, left.first), "its ffmpeg still runs, so somebody may be writing there"
      File.delete(out)
      stop_left(pid)
      assert ends_soon?(pid)

      make(built, path, out: out)

      assert_equal [File.basename(path), "another.mp4.writing", "mine.writing", "next.mp4"].sort,
                   Dir.children(folder).sort
    end
  end

  # --- Ctrl-C ---

  # Where `vblank film` writes how far it is. The first time it writes that every frame is done it
  # runs the block, then stops the program as Ctrl-C does.
  class Interrupted < StringIO
    # +before+ is not a block: StringIO.new warns when it is given one.
    def initialize(before)
      super()
      @before = before
    end

    def puts(*words)
      super
      return unless @before && words.first.to_s.end_with?("100%")

      @before.call
      @before = nil
      raise Interrupt
    end
  end

  private def with_ffmpeg_on_the_path(tool)
    was = ENV.fetch("PATH")
    ENV["PATH"] = "#{File.dirname(tool)}#{File::PATH_SEPARATOR}#{was}"
    yield
  ensure
    ENV["PATH"] = was
  end

  private def recording_film(path, tool)
    require "vblank/cli"
    require "vblank/cli/recording_film"
    with_ffmpeg_on_the_path(tool) { VBlank::CLI::RecordingFilm.new(path, out: nil) }
  end

  def test_ctrl_c_stops_the_video
    with_recording do |game, path, folder, tools|
      film = recording_film(path, stages(tools, join: "sleep 3; echo v > \"$out\""))
      before = File.binread(path)
      words = Interrupted.new(-> {})

      error = assert_raises(Thor::Error) { film.make(game_source(game), out: words) }

      assert_match(/No video was made/, error.message)
      assert_nothing_made(folder, path, before)
    end
  end

  def test_ctrl_c_as_the_video_is_finished_reports_the_video
    with_recording do |game, path, _folder, tools|
      film = recording_film(path, stages(tools, join: "sleep 1; echo v > \"$out\""))
      video = RecordingVideo.video_path(path)
      words = Interrupted.new(-> { sleep 0.01 until File.exist?(video) })

      film.make(game_source(game), out: words)

      assert_includes words.string, "Video: #{video}"
    end
  end

  # --- the command's refusals ---

  # `vblank film` run in this process: what it wrote, and whether it succeeded.
  private def film_here(*arguments)
    require "vblank/cli"
    ok = true
    out, err = capture_io do
      VBlank::CLI.start(["film", *arguments])
    rescue SystemExit => e
      ok = e.success?
    end
    [out + err, ok]
  end

  private def game_file_in(folder)
    File.join(folder, "filmed.rb").tap { |file| File.write(file, GAME_FILE) }
  end

  def test_a_recording_that_cannot_be_read_is_refused_in_words
    skip_for_machine "Windows has no permission that stops a file's owner reading it" if Gem.win_platform?
    skip_for_machine "root reads every file" if Process.uid.zero?

    with_recording do |_game, path, _folder, tools|
      File.chmod(0, path)

      words, ok = film_here(game_file_in(tools), "--recording", path)

      refute ok
      assert_match(/The recording .* cannot be read\./, words)
    end
  end

  def test_a_game_that_ruby_cannot_play_yet_is_refused_in_words
    with_game_recording do |_built, path, _folder, _tools, game_file|
      cannot = Object.new
      def cannot.live_source(_program) = raise(VBlank::IR::Backends::Ruby::RuntimeGap.new("mode 9", "no"))

      words, ok = while_swapped(VBlank::IR::Backends::Ruby, :new, -> { cannot }) do
        film_here(game_file, "--recording", path)
      end

      refute ok
      assert_match(/cannot play .* as Ruby yet.*mode 9/, words)
    end
  end

  # A game file for the made-up port: +original+ is `original`, with a copy, or `original_nowhere`.
  private def port_file(folder, original)
    File.join(folder, "port.rb").tap do |file|
      File.write(file, <<~RUBY)
        require "shell_tests"
        maker = Class.new do
          include ShellTests
          def game(folder) = port(#{original}(folder))
        end
        maker.new.game(#{folder.inspect})
      RUBY
    end
  end

  # The port played as a shell plays it, recorded, and the folder its data pack is in.
  private def shell_recording(folder)
    pack = all_in_one_pack
    kept = File.join(folder, "kept")
    Dir.mkdir(kept)
    File.binwrite(File.join(kept, VBlank::Original::ShellFacts::PACK_FILE), pack)
    built = VBlank::Original::Shell.build(port_without_copy(folder), err: nil)
    source = VBlank::IR::Backends::Ruby.new.live_source(built.game)
    game = VBlank::IR::Backends::Ruby::LiveGame.new(source).hand_file(pack)
    recorder = InputRecorder.new(folder: File.join(folder, "recordings"), title: "Made Up")
    Session.new(game: game).play(RecordingDevice.new(frames: 20, recorder: recorder))
    [recorder.path, kept]
  end

  def test_the_video_of_a_shells_recording_reads_the_shells_data_pack
    ffmpeg
    Dir.mktmpdir do |folder|
      path, kept = shell_recording(folder)
      file = port_file(folder, "original_nowhere")

      words, ok = film_here(file, "--recording", path, "--shell", "--pack-folder", kept)

      assert ok, words
      video = RecordingVideo.video_path(path)
      assert_equal InputRecording.read(path).frames, Integer(probe(video)["video"]["nb_read_frames"])
      File.delete(video)

      words, ok = film_here(file, "--recording", path)

      refute ok
      assert_match(/made with vblank run --shell\. Add --shell\./, words)

      words, ok = film_here(port_file(folder, "original"), "--recording", path)

      refute ok
      assert_match(/made with vblank run --shell\. Add --shell\./, words)

      # A shell's game that has changed since, which neither build of it now made.
      changed = File.join(folder, "changed.recording")
      File.write(changed, File.read(path).gsub(/^(build \S+) \S+$/) { "#{Regexp.last_match(1)} #{"e" * 64}" }
                                        .sub(/^game .*\n/, ""))
      words, ok = film_here(port_file(folder, "original"), "--recording", changed)

      refute ok
      assert_match(/made with vblank run --shell\. Add --shell\./, words)

      other = File.join(folder, "other.recording")
      File.write(other, File.read(path).sub(/^data .*$/, "data #{"d" * 64}"))
      words, ok = film_here(file, "--recording", other, "--shell", "--pack-folder", kept)

      refute ok
      assert_match(/data pack has changed/, words)

      words, ok = film_here(file, "--recording", path, "--shell", "--pack-folder", folder)

      refute ok
      assert_match(/There is no data pack at .*--pack-folder/, words)
    end
  end

  def test_a_recording_made_without_shell_names_the_flag_to_leave_out
    ffmpeg
    Dir.mktmpdir do |folder|
      file = port_file(folder, "original")
      VBlank.forget_registered_games!
      load file
      built = VBlank.registered_games.last.checked_program(err: StringIO.new, console: :gba)
      path = record(built, folder, frames: 10)

      words, ok = film_here(file, "--recording", path, "--shell", "--pack-folder", folder)

      refute ok
      assert_match(/without --shell\. Leave out --shell\./, words)

      words, ok = film_here(port_file(folder, "original_nowhere"), "--recording", path, "--shell", "--pack-folder", folder)

      refute ok
      assert_match(/another version of the game.*leave out --shell/, words)
    end
  end

  GAME_FILE = <<~RUBY
    VBlank.game "Filmed", consoles: %i[gba] do
      n = 0
      game_loop do
        n += 1
        beep :blip if n % 7 == 0
        clear_screen(:red) if n % 2 == 1
        clear_screen(:blue) if n % 2 == 0
      end
    end
  RUBY

  private def film(folder, *arguments)
    Open3.capture2e(VBlank::IR::Backends::Ruby::PROGRAM_ENVIRONMENT, RbConfig.ruby, "-I", VBlank.root.join("lib").to_s,
                    VBlank.root.join("bin", "vblank").to_s, "film", *arguments, chdir: folder)
  end

  def test_vblank_film_makes_the_video_of_a_recording
    ffmpeg
    Dir.mktmpdir do |folder|
      game_file = File.join(folder, "filmed.rb")
      File.write(game_file, GAME_FILE)
      VBlank.forget_registered_games!
      load game_file
      built = VBlank.registered_games.last.checked_program(err: StringIO.new, console: :gba)
      path = record(built, folder, frames: 20)

      words, status = film(folder, "filmed.rb", "--recording", path)

      assert status.success?, words
      video = RecordingVideo.video_path(path)
      assert_includes words, File.basename(video)
      assert_equal InputRecording.read(path).frames, Integer(probe(video)["video"]["nb_read_frames"])

      words, status = film(folder, "filmed.rb", "--recording", path)

      refute status.success?, words
      assert_match(/There is a video at .*already/, words)

      words, status = film(folder, "filmed.rb", "--recording", path, "--frames", "10")

      refute status.success?, words
      assert_match(/--frames/, words)
    end
  end
end
