# frozen_string_literal: true

require "pathname"
require_relative "approved_pictures"

module VBlank
  module Testing
    # A game's project folder, for the approved pictures: found from any folder inside it, and
    # asked which tests its Ruby files still hold.
    class ProjectFolder
      # A folder that holds one of these is a project's.
      MARKS = Ractor.make_shareable(["#{ApprovedPictures::FOLDER}/#{ApprovedPictures::LIST_FILE}", "Gemfile",
                                     "Rakefile"])

      # Folders that hold none of the project's own files.
      NOT_SOURCE_FOLDERS = Ractor.make_shareable(["build/", "vendor/", "node_modules/", "coverage/", "tmp/", "log/",
                                                  "#{ApprovedPictures::FOLDER}/"])

      # +folder+, or the nearest folder it is in, that is a project's, short of the person's
      # home folder; nil for none.
      def self.holding(folder)
        upwards(folder).find { |at| MARKS.any? { |mark| File.file?(File.join(at, mark)) } }
      end

      # The folders that +folder+ is in, the nearest first, short of the person's home folder.
      def self.above(folder) = upwards(folder).drop(1)

      def self.upwards(folder)
        home = Dir.home
        Pathname.new(File.expand_path(folder)).ascend.map(&:to_s).take_while { |at| at != home }
      end
      private_class_method :upwards

      def initialize(folder)
        @folder = folder
      end

      # The project's files with one of +endings+, as paths from its folder.
      def files(endings)
        Dir.glob("**/*.{#{endings.join(',')}}", base: @folder).reject { |file| file.start_with?(*NOT_SOURCE_FOLDERS) }
      end

      # Whether a Ruby file of the project still has the test +name+, as minitest names it:
      # "GameTest#test_moves". A test a file makes from parts of a name is not found.
      def holds_test?(name)
        method = name.split("#", 2).last.to_s.sub(/\Atest_\d{4}_/, "") # a spec's test is numbered
        return true if method.empty?

        word = /(?<![A-Za-z0-9_])#{Regexp.escape(method.b)}(?![A-Za-z0-9_?!])/n
        ruby_texts.any? { |text| word.match?(text) }
      end

      private

      # As bytes, since a file of a project need not be UTF-8.
      def ruby_texts
        @ruby_texts ||= files(["rb"]).map { |file| File.join(@folder, file) }
                                     .select { |path| File.file?(path) }
                                     .map { |path| File.binread(path) }
      end
    end
  end
end
