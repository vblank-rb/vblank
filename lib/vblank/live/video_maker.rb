# frozen_string_literal: true

module VBlank
  module Live
    # The video a window is making, and why those it could not make were not made. It belongs to the
    # window, not to the screen of recordings (RecordingsScreen), so a video goes on being made,
    # and is found again with its progress, when the window's game is replaced.
    class VideoMaker
      MADE = "The video is made"
      NOT_MADE = "The video was not made. See Recordings."
      BUSY = "A video is being made already. Wait until it is done, or stop it."

      # The video of +path+ ended as +outcome+ (a VideoJob::Outcome).
      Finished = Data.define(:path, :outcome)

      def initialize
        @job = @path = @news = nil
        @failures = {}
      end

      # Starts the video of the recording at +path+; the block gives the job (VideoJob), and can
      # raise RecordingVideo::Failed.
      def start(path)
        raise RecordingVideo::Failed, BUSY if @job

        @job = yield
        @path = path
        @failures.delete(path)
      end

      def busy? = !@job.nil?

      def making?(path) = busy? && path == @path

      def percent = @job.frames ? 100 * @job.frames_done / @job.frames : 0

      # Stops the video being made; #tick then finds it ended.
      def stop = @job&.cancel

      # Why the video of +path+ was not made, or nil.
      def failure(path) = @failures[path]

      # Takes a job that has ended, and gives how (Finished), or nil.
      def tick
        return nil unless @job&.finished?

        finished = Finished.new(path: @path, outcome: @job.wait)
        @job = @path = nil
        case finished.outcome.state
        when :done then @news = MADE
        when :failed
          @failures[finished.path] = finished.outcome.words
          @news = NOT_MADE
        end
        finished
      end

      # What the last video that ended has to say, once, or nil.
      def take_news
        news = @news
        @news = nil
        news
      end
    end
  end
end
