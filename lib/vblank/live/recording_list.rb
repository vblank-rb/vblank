# frozen_string_literal: true

module VBlank
  module Live
    # The recordings in a game's folder, newest first, as the recordings screen (RecordingsScreen)
    # lists them. Their names are read as the list is made; what a row says about a recording is
    # read from its file only when asked (#read), a recording at a time, since a recording holds the
    # game's whole state and a folder can hold hundreds.
    class RecordingList
      # What is known of one recording. +status+ is :ready (its video can be made), :made,
      # :other_version (made on another build of the game), :damaged or :recording (being written
      # now); +made+ and +seconds+ are nil where the file cannot be read.
      Row = Data.define(:path, :made, :seconds, :status)

      # A name InputRecorder gives: the date, the time, and a number for one made the same second.
      NAME = /\A(\d{4}-\d\d-\d\d \d\d-\d\d-\d\d)(?: (\d+))?\z/

      # The video of the recording at +path+: beside it, with its name (RecordingVideo).
      def self.video_path(path) = File.join(File.dirname(path), "#{File.basename(path, ".*")}.mp4")

      # The recording at +path+ by the name it is shown by: a file's name can hold bytes that are no
      # letters, shown as "?".
      def self.shown_name(path)
        File.basename(path.b).dup.force_encoding(Encoding::UTF_8).scrub("?").delete_suffix(InputRecorder::EXTENSION)
      end

      # +digest+ is the running game's build (LiveGame#build_digest) and +source_digest+ the SHA-256
      # of its Ruby; the block gives the path being recorded now, or nil. +names+ gives the files of
      # a folder, for a test of names no test can make on this computer.
      def initialize(folder, digest:, source_digest: nil, names: ->(at) { Dir.children(at) }, &recording_now)
        @folder = folder
        @names = names
        @digest = digest
        @source_digest = source_digest
        @recording_now = recording_now || -> {}
        @read = {}
        @stamps = {}
        refresh
      end

      # The recordings' paths, newest first.
      attr_reader :paths

      # Reads the folder's names again. What was read of a file that has not changed is kept.
      def refresh
        names = File.directory?(@folder) ? @names.call(@folder) : []
        names = names.select { |name| name.b.end_with?(InputRecorder::EXTENSION) }
        @paths = names.sort_by { |name| age_key(name) }.reverse.map { |name| File.join(@folder, name) }
        @read.delete_if { |path, _| @stamps[path] != stamp(path) }
      rescue SystemCallError
        @paths = []
      end

      # The row of +path+ as last read, or nil where it has not been read. Whether its video is
      # there, and whether it is being recorded now, are looked at each time.
      def row(path)
        read = @read[path] or return nil

        if path == @recording_now.call then read.with(status: :recording)
        elsif %i[ready other_version].include?(read.status) && File.exist?(RecordingList.video_path(path))
          read.with(status: :made)
        else read
        end
      end

      # Reads +path+ and gives its row.
      def read(path)
        @stamps[path] = stamp(path)
        @read[path] = row_from(path)
        row(path)
      end

      private

      # A file's time of change and size, by which a changed one is read again; nil for one gone.
      def stamp(path)
        stat = File.stat(path)
        [stat.mtime, stat.size]
      rescue SystemCallError
        nil
      end

      def age_key(name)
        shown = RecordingList.shown_name(name)
        stamp, number = NAME.match(shown)&.captures
        stamp ? [stamp, number.to_i] : [shown, 0]
      end

      # Whether some Ruby at hand can make the video of +recording+ (KeptGames.choose).
      def playable?(recording)
        recording.digest == @digest || (!recording.game.nil? && recording.game == @source_digest) ||
          KeptGames.kept?(@folder, recording.game)
      end

      def row_from(path)
        recording = InputRecording.read(path)
        Row.new(path: path, made: recording.made, seconds: (recording.frames / recording.frame_rate).to_f,
                status: playable?(recording) ? :ready : :other_version)
      rescue InputRecording::Unreadable, SystemCallError
        Row.new(path: path, made: nil, seconds: nil, status: :damaged)
      end
    end
  end
end
