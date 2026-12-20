# frozen_string_literal: true

module VBlank
  module Testing
    # Where a game's end-to-end tests are: the folder `test/whole`. A test there builds the whole
    # game from power-on (SlicedTests, `whole_game`), and a test anywhere else builds a slice. The
    # folder is the one thing that tells the two apart, so the rake tasks (RakeTasks, GoldenTask,
    # SuiteGroups) and the declarations read it from here.
    module WholeFolder
      FOLDER = "test/whole"

      # Is +path+ a file in the folder, as a path from the folder rake runs in, or under one that
      # holds it (`/game/test/whole/test_x.rb`)? The folder is the same for every game, since the
      # test process and the rake tasks must agree on it without being told.
      def self.whole?(path)
        clean = path.to_s.delete_prefix("./")
        clean.start_with?("#{FOLDER}/") || clean.include?("/#{FOLDER}/")
      end

      # +files+ without the whole-game tests, which `rake test`, the golden path and the groups
      # leave out.
      def self.suite(files) = files.to_a.reject { |file| whole?(file) }

      # The whole-game tests among +files+, which `rake test:whole` plays.
      def self.whole(files) = files.to_a.select { |file| whole?(file) }
    end
  end
end
