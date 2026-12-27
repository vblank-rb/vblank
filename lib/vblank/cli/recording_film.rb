# frozen_string_literal: true

require "digest/sha2"
require_relative "../live"

module VBlank
  class CLI < Thor
    # `vblank film GAME --recording FILE`: the video of a recording that `vblank run` made. What
    # can be refused is refused when it is made, before the game is built, since a build takes a
    # while. #make then makes the video (Live::VideoJob) and writes how far it has come.
    class RecordingFilm
      # The options of `vblank film` that go with --recording. A recording holds its own presses,
      # frames and pictures, and its video always has its sound.
      OPTIONS = %w[recording out console set slice shell pack_folder].freeze
      # How often the line that shows how far it is can change, in seconds.
      REFRESH_SECONDS = 0.2
      # What another build of the game is told, when nothing shows what made the recording.
      OTHER_VERSION = "This recording was made on another version of the game, so it cannot be played."
      STOPPED = "Stopped. No video was made. The recording is as it was."
      KEPT = "The video is made with the game kept from when the recording was made."

      # The folder vblank run keeps +game+'s recordings in, nil where it cannot be found.
      def self.recordings_folder(game)
        states = Live::StateSlots.folder_name(title: game.title, code: game.identifying_code)
        folder = Live::SDL.pref_folder(states) or return nil
        File.join(folder, Live::InputRecorder::FOLDER)
      rescue Live::SDL::Missing
        nil
      end

      def self.refuse_other_options!(options)
        given = options.to_h.reject { |name, value| OPTIONS.include?(name.to_s) || value.nil? || value == [] }
        return if given.empty?

        switches = given.keys.map { |name| "--#{name.to_s.tr("_", "-")}" }.join(" and ")
        raise Thor::Error, "#{switches} does not go with --recording. A recording holds which buttons are pressed " \
                           "and how long the video is, and its video has its sound. With --recording, use only " \
                           "--out, --console, --set, --slice, --shell and --pack-folder."
      end

      # The data pack in +folder+, where no build says what it must hold: the caller checks it
      # against the SHA-256 the recording names.
      def self.pack_in(folder)
        path = File.join(folder, Original::ShellFacts::PACK_FILE)
        File.binread(path) if File.file?(path)
      rescue SystemCallError => e
        raise Thor::Error, "The data pack cannot be read: #{e.message}"
      end

      # The data pack a shell kept (Live::Shell) for the game of +facts+ (Original::ShellFacts), in
      # +folder+, or where `vblank run --shell` keeps it when +folder+ is nil.
      def self.kept_pack(facts, folder)
        folder ||= Live::SDL.pref_folder(facts.folder) or
          raise Thor::Error, "The folder of the data pack cannot be found. Give it with --pack-folder."
        path = File.join(folder, facts.pack_file)
        unless File.file?(path)
          raise Thor::Error, "There is no data pack at #{path}. Play the game once with vblank run --shell, then " \
                             "make the video. If the pack is in another folder, give that folder with --pack-folder."
        end
        bytes = File.binread(path)
        refusal = facts.pack_rules.refusal(bytes)
        raise Thor::Error, Original::ShellFacts.kept_pack_refused_message(facts.releases_title, path, refusal) if refusal

        bytes
      rescue SystemCallError => e
        raise Thor::Error, "The data pack cannot be read: #{e.message}"
      rescue Live::SDL::Missing => e
        raise Thor::Error, "#{e.message} Or give the folder of the data pack with --pack-folder."
      end

      # The recording's console, to build the game for.
      def console = @recording.console

      def initialize(recording_path, out:)
        raise Thor::Error, "I cannot find the recording #{recording_path}." unless File.file?(recording_path)

        @recording_path = File.expand_path(recording_path)
        @out = out ? File.expand_path(out) : Live::RecordingVideo.video_path(@recording_path)
        refuse_other_ending!
        Live::RecordingVideo.refuse_existing_video!(@out)
        @recording = read_recording
        @ffmpeg = Live::RecordingVideo.find_ffmpeg
      end

      # Whether it was made by a game with a data pack, which only a shell's recording names.
      def shell? = !@recording.data.nil?

      # The Ruby kept from when the recording was made, nil where none was or it is damaged. Only
      # +game+'s own folder of recordings is looked in (Live::KeptGames). It needs no build.
      def kept_source(game)
        folder = RecordingFilm.recordings_folder(game)
        folder && Live::KeptGames.fetch(folder, @recording.game)
      rescue Live::RecordingVideo::Failed
        nil # #source_for says so where no other Ruby can make the video
      end

      # What makes the video now that +game+ is built as +program+ (Live::KeptGames.choose): the
      # game's Ruby as text, and whether it is the kept one. nil where neither made the recording.
      def source_for(program, game)
        running = IR::Backends::Ruby::LiveGame.new(IR::Backends::Ruby.new.live_source(program))
        matches = Network::Fingerprint.of(program, title: "").digest == @recording.digest
        chosen = Live::KeptGames.choose(@recording, folder: RecordingFilm.recordings_folder(game),
                                                    running: running.source_digest, build_matches: matches)
        return unless chosen

        chosen == :running ? [running.source, false] : [chosen, true]
      end

      # Refuses a data pack other than the one the recording was made with.
      def refuse_changed_pack!(data_pack)
        Live::KeptGames.refuse_changed_pack!(@recording, data_pack && Digest::SHA256.hexdigest(data_pack))
      end

      # Whether the build of +program+ is the one that made the recording.
      def made_by?(program) = Network::Fingerprint.of(program, title: "").digest == @recording.digest

      # Makes the video with +source+, a game's Ruby, +kept+ saying whether it is a kept game's,
      # handed +data_pack+ where it is a shell's, writing how far it is to +out+. Ctrl-C stops it.
      def make(source, out:, data_pack: nil, kept: false)
        job = Live::VideoJob.start(@recording_path, source: source, out: @out, ffmpeg: @ffmpeg,
                                                    data_pack: data_pack, kept: kept)
        finish(job, out)
      end

      private

      def read_recording
        Live::InputRecording.read(@recording_path)
      rescue SystemCallError
        raise Thor::Error, "The recording #{@recording_path} cannot be read."
      end

      def refuse_other_ending!
        return if File.extname(@out).casecmp?(Live::RecordingVideo::ENDING)

        raise Thor::Error, "--out must end in .mp4, such as build/play.mp4."
      end

      # Waits for +job+ and reports how it ended. A Ctrl-C that arrives when the video is already
      # made finds it made.
      def finish(job, out)
        begin
          outcome = watch(job, out)
        rescue Interrupt
          outcome = job.stop
        ensure
          job.stop
        end
        case outcome.state
        when :done then out.puts "Video: #{@out}"
        when :cancelled then raise Thor::Error, STOPPED
        when :failed then raise Thor::Error, outcome.words
        end
      end

      # Writes how far +job+ is until it ends: one line rewritten on a terminal, and a line for
      # each quarter where the words go to a file or a pipe.
      def watch(job, out)
        quarters = 0
        until job.finished?
          sleep REFRESH_SECONDS
          next unless job.frames

          percent = 100 * job.frames_done / job.frames
          if out.tty?
            out.print "\rMaking the video  #{percent}%"
          elsif percent / 25 > quarters
            quarters = percent / 25
            out.puts "Making the video  #{percent}%"
          end
        end
        out.puts if out.tty? && job.frames
        job.wait
      end
    end
  end
end
