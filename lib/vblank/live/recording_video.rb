# frozen_string_literal: true

require "fileutils"

module VBlank
  module Live
    # A recording (InputRecording) made into an MP4 with its sound: the recording is replayed with
    # no window (InputReplay), as fast as the computer can, and each frame's picture and samples go
    # to ffmpeg. Picture and sound come from the same replay, a frame at a time, so neither can
    # drift from the other however long the recording is.
    #
    #   video = RecordingVideo.new(path, out: RecordingVideo.video_path(path), ffmpeg: RecordingVideo.find_ffmpeg)
    #   video.make(game) { |done, frames| ... }
    #
    # The video plays at the console's own frame rate, which is not a whole number (an Advance
    # draws 262144/4389 frames a second), and each pixel is a square a whole number of pixels wide,
    # enough for 720 lines or more. The window's red dot, menu and messages are drawn over the
    # game's picture and are never part of it, so they are not in the video.
    #
    # The work is done in a folder of its own beside the video (VideoWorkFolder), and the video
    # gets its name only when it is whole. A video that is not made, for any reason, leaves nothing
    # behind. The recording is only read.
    #
    # ### Free space
    #
    # The sound is kept in a file as it comes, not compressed, until the pictures are done: about
    # 690 MB for each hour of recording. The video itself is far smaller.
    #
    # It names only its arguments and the game, so it can run in a Ractor (VideoJob).
    class RecordingVideo
      # No video was made. The message is for a person.
      class Failed < StandardError; end

      # The maker was told to stop. No video was made.
      class Cancelled < StandardError; end

      # ffmpeg stopped reading the pictures.
      class PictureInputClosed < StandardError; end

      ENDING = ".mp4"
      MINIMUM_LINES = 720

      # Where ffmpeg is looked for after the PATH. A program started from the Finder has a PATH
      # without the folders Homebrew installs into.
      FFMPEG_FOLDERS = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].freeze

      # The first ffmpeg with every option used here: -fps_mode is new in 5.1 (doc/ffmpeg.texi of
      # the release/5.1 branch has it, and that of release/5.0 does not).
      OLDEST_FFMPEG = Gem::Version.new("5.1")

      # The console's colours as ffmpeg names them: 15 bits a pixel, red in the low five.
      PIXEL_FORMAT = "bgr555le"
      # How many of ffmpeg's last lines a failure shows.
      FFMPEG_LINES_SHOWN = 5
      # How long to wait between looks at whether ffmpeg has finished joining.
      JOIN_POLL_SECONDS = 0.02

      # ffmpeg is in a process group of its own, so that Ctrl-C in a terminal reaches only this
      # program, which then stops ffmpeg and removes what it made.
      OWN_PROCESS_GROUP = (Gem.win_platform? ? { new_pgroup: true } : { pgroup: true }).freeze

      # The path of ffmpeg, from the folders of +search_path+ (a PATH's) and then +folders+.
      def self.find_ffmpeg(search_path = ENV.fetch("PATH", ""), folders: FFMPEG_FOLDERS)
        found = Messages::OutsideProgram::FFMPEG.find([search_path, *folders].join(File::PATH_SEPARATOR))
        unless found.usable?
          why = found.missing? ? "This computer does not have ffmpeg, which makes the video." : found.complaint
          raise Failed, "#{why} #{found.program.how_to_get}"
        end
        refuse_old_ffmpeg!(found.version)
        found.path
      end

      # +first_line+ is what `ffmpeg -version` printed first. A build from a day's source names no
      # release ("N-110000-g...", "2024-01-01-git-..."), and is taken as new.
      def self.refuse_old_ffmpeg!(first_line)
        release = first_line[/\Affmpeg version n?(\d+\.\d+(?:\.\d+)?)(?![\d-]*-git)/, 1]
        return if release.nil? || Gem::Version.new(release) >= OLDEST_FFMPEG

        raise Failed, "The ffmpeg installed is #{release}. The video of a recording needs ffmpeg " \
                      "#{OLDEST_FFMPEG} or later. #{how_to_update}"
      end

      def self.how_to_update(system = Messages::OutsideProgram::SYSTEM)
        case system
        when :windows then "To update it on Windows, run `winget upgrade Gyan.FFmpeg`."
        when :mac then "To update it on a Mac, run `brew upgrade ffmpeg`."
        when :linux then "To update it on Linux, get a newer one from https://ffmpeg.org/download.html."
        end
      end
      private_class_method :refuse_old_ffmpeg!, :how_to_update

      # The video of the recording at +recording_path+: beside it, with its name.
      def self.video_path(recording_path)
        File.join(File.dirname(recording_path), "#{File.basename(recording_path, ".*")}#{ENDING}")
      end

      # How many times the size of a picture +height+ lines high each pixel is shown.
      def self.scale_for(height) = (MINIMUM_LINES + height - 1) / height

      def self.refuse_existing_video!(path)
        return unless File.exist?(path)

        raise Failed, "There is a video at #{path} already. It was not changed. To make the video again, " \
                      "move or delete that file, or give another path with --out."
      end

      def initialize(recording_path, out:, ffmpeg:)
        @recording_path = recording_path
        @out = out
        @ffmpeg = ffmpeg
      end

      # Makes the video of the recording as +game+ plays it (a LiveGame not yet played, handed its
      # data pack where it needs one), and gives back its path. The block is told after each frame
      # how many are done, and of how many. +cancelled+ is asked before each frame, and while
      # ffmpeg finishes: true stops the work.
      #
      # Raises InputRecording::Unreadable for a recording that cannot be replayed on this game,
      # Cancelled when stopped, and Failed for everything else.
      def make(game, cancelled: -> { false }, &progress)
        RecordingVideo.refuse_existing_video!(@out)
        recording = read_recording
        removing_folders_on_failure(File.dirname(@out)) do
          VideoWorkFolder.open(@out, @recording_path) { |work| build_in(work, recording, game, cancelled, &progress) }
        end
        @out
      rescue SystemCallError => e
        raise Failed, not_written_message(e)
      rescue IR::ProgramError => e
        raise Failed, "The video was not made. The game stopped as the recording played: #{e.message}"
      end

      private

      def read_recording
        recording = InputRecording.read(@recording_path)
        raise Failed, "This recording holds no frames, so there is no video to make." if recording.frames.zero?

        recording
      rescue SystemCallError
        raise Failed, "The recording #{@recording_path} cannot be read."
      end

      def not_written_message(error) = "The video was not made. #{WriteFailure.sentence(error, File.dirname(@out))}"

      # Makes +folder+ and the folders above it that are not there, yields, and where the block
      # does not finish removes those it made that are empty.
      def removing_folders_on_failure(folder)
        missing = []
        at = File.expand_path(folder)
        until File.exist?(at)
          missing << at
          at = File.dirname(at)
        end
        finished = false
        begin
          FileUtils.mkdir_p(folder)
          yield
          finished = true
        ensure
          remove_empty_folders(missing) unless finished
        end
      end

      # +folders+, deepest first.
      def remove_empty_folders(folders)
        folders.each do |folder|
          Dir.rmdir(folder)
        rescue SystemCallError
          break # something else is in it, so it stays, and so do those above
        end
      end

      def build_in(work, recording, game, cancelled, &progress)
        video = work.file("video.mp4")
        write_pictures_and_sound(recording, game, work, cancelled, &progress)
        join(game, work, video, cancelled)
        RecordingVideo.refuse_existing_video!(@out)
        File.rename(video, @out)
      end

      def open_sound(path) = File.open(path, "wb")

      def open_picture_pipe(command, work)
        starting_ffmpeg { IO.popen(command, "wb", **ffmpeg_spawn_options(work)) }
      end

      def ffmpeg_spawn_options(work) = { err: work.file("ffmpeg.txt"), **OWN_PROCESS_GROUP, **work.lock_handed_on }

      def starting_ffmpeg
        yield
      rescue Errno::ENOENT, Errno::EACCES, Errno::ENOEXEC
        raise Failed, "The video was not made. ffmpeg could not be started: #{@ffmpeg}. It was there before, " \
                      "and now it is not there or cannot run."
      end

      def write_pictures_and_sound(recording, game, work, cancelled)
        sound = open_sound(work.file("sound.pcm"))
        pipe = open_picture_pipe(picture_command(recording, game, work.file("pictures.mp4")), work)
        done = 0
        InputReplay.new(recording).play(game) do |pixels, left, right|
          raise Cancelled if cancelled.call

          send_to_ffmpeg { pipe.write(pixels.pack("v*")) }
          sound.write(left.zip(right).flatten!.pack("s<*"))
          done += 1
          yield done, recording.frames if block_given?
        end
        send_to_ffmpeg { pipe.close }
        refuse_ffmpeg_failure!(Process.last_status, work)
      rescue PictureInputClosed
        # ffmpeg has ended or is ending. What it printed tells why.
        close_picture_pipe(pipe)
        refuse_ffmpeg_failure!(nil, work)
      ensure
        stop_picture_pipe(pipe)
        sound&.close
      end

      # A write to a program that has ended raises EPIPE, and on Windows it can raise EINVAL.
      def send_to_ffmpeg
        yield
      rescue Errno::EPIPE, Errno::EINVAL
        raise PictureInputClosed
      end

      def picture_command(recording, game, out)
        scale = RecordingVideo.scale_for(game.height)
        # Each pixel copied into a square, with no smoothing, and the colours written the way a
        # high definition video is read (BT.709), which the file then names.
        #
        # ffmpeg reads a rate given with -r only as near as two small numbers can come, and a
        # console's rate has large ones (3579545/59736). So the file's clock ticks the rate's
        # top number of times a second, and frame N is stamped N times the bottom number.
        rate = recording.frame_rate
        filter = "scale=#{game.width * scale}:#{game.height * scale}:flags=neighbor:out_color_matrix=bt709:" \
                 "out_range=tv,settb=#{rate.denominator}/#{rate.numerator},setpts=N"
        Diagnostics::VideoEncoding.picture_pipe(
          @ffmpeg, pixel_format: PIXEL_FORMAT, width: game.width, height: game.height, rate: rate, out: out,
          output: ["-vf", filter, "-fps_mode", "passthrough", "-enc_time_base", "#{rate.denominator}:#{rate.numerator}",
                   "-video_track_timescale", rate.numerator.to_s, "-colorspace", "bt709",
                   "-color_primaries", "bt709", "-color_trc", "bt709", "-crf", "18"]
        )
      end

      def close_picture_pipe(pipe)
        pipe.close unless pipe.closed?
      rescue Errno::EPIPE, Errno::EINVAL
        nil
      end

      def stop_picture_pipe(pipe)
        return if pipe.nil? || pipe.closed?

        stop_process(pipe.pid)
        close_picture_pipe(pipe)
      end

      def stop_process(pid)
        Process.kill(:KILL, pid)
      rescue Errno::ESRCH
        nil # it ended already
      end

      def join(game, work, out, cancelled)
        command = Diagnostics::VideoEncoding.join(@ffmpeg, pictures: work.file("pictures.mp4"),
                                                           sound: work.file("sound.pcm"), out: out,
                                                           sound_input: ["-f", "s16le", "-ar", game.sound_rate.to_s,
                                                                         "-ac", "2"])
        pid = starting_ffmpeg { Process.spawn(*command, in: File::NULL, out: File::NULL, **ffmpeg_spawn_options(work)) }
        refuse_ffmpeg_failure!(wait_unless_cancelled(pid, cancelled), work)
      end

      def wait_unless_cancelled(pid, cancelled)
        status = nil
        until status
          raise Cancelled if cancelled.call

          _, status = Process.wait2(pid, Process::WNOHANG)
          sleep(JOIN_POLL_SECONDS) unless status
        end
        status
      ensure
        unless status
          stop_process(pid)
          Process.wait(pid)
        end
      end

      # +status+ is how ffmpeg ended, nil where it stopped reading before it was done.
      def refuse_ffmpeg_failure!(status, work)
        return if status&.success?

        # A file's name in ffmpeg's words can be bytes that are not UTF-8.
        printed = File.binread(work.file("ffmpeg.txt")).force_encoding(Encoding::UTF_8).scrub
        shown = printed.lines.map(&:strip).reject(&:empty?).last(FFMPEG_LINES_SHOWN)
        raise Failed, not_written_message(Errno::ENOSPC.new) if shown.any?(/No space left on device/)

        words = shown.empty? ? "and it gave no reason." : "and it printed:\n  #{shown.join("\n  ")}"
        raise Failed, "The video was not made: ffmpeg could not make the video, #{words}"
      end
    end
  end
end
