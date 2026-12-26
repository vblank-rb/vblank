# frozen_string_literal: true

require_relative "waiting_picture"

module VBlank
  module Testing
    # The line a run ends with where pictures wait for a person (PlayPictures), right after
    # minitest's counts: a run with only those does not fail, and must not read as one where
    # everything was checked.
    #
    # A reporter rather than anything kept by the tests, because it reads results the runner
    # already hands it and so keeps nothing the tests could share.
    class PicturesWaiting < Minitest::AbstractReporter
      def initialize(io = $stdout)
        super()
        @io = io
        @pictures = []
        @folders = []
      end

      def record(result)
        return unless WaitingForPerson === result.failure

        @pictures |= result.failure.waiting_pictures
        @folders |= [result.failure.approve_folder]
      end

      def report
        message = WaitingPicture.end_of_run_message(@pictures, @folders)
        @io.puts "\n#{message}" if message
      end
    end
  end
end

module Minitest
  def self.plugin_pictures_waiting_init(_options) = reporter << VBlank::Testing::PicturesWaiting.new
end
Minitest.extensions << "pictures_waiting"
