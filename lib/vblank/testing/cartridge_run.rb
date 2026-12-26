# frozen_string_literal: true

module VBlank
  module Testing
    # One game's cartridge for one console, played with the presses of a play and compared with the
    # model on every pass (the console's checked run). Testing::ConsolePlay says what a test sees.
    class CartridgeRun
      # How many frames each pass took, +took+ a count a pass from the first, and +setting_up+ the
      # frames before the first pass was shown, as the model is told them. A pass left out of +took+
      # takes one frame.
      PassPace = Data.define(:took, :setting_up) do
        def self.kept_up = new(took: [], setting_up: 0)

        def frames_for(pass) = took.fetch(pass - 1, 1)

        # The pace of the first +passes+ passes, so that two can be compared.
        def up_to(passes) = with(took: (1..passes).map { |pass| frames_for(pass) })

        # The buttons of each frame of the screen, from the buttons of each pass after the first:
        # every frame of a pass holds what the next pass takes.
        def buttons_by_screen_frame(presses)
          presses.each_with_index.flat_map { |held, at| [held] * frames_for(at + 1) }
        end
      end

      # What the cartridge did: the +pace+ it played at; the +difference+ from the model in words
      # and the +pass+ it starts at, nil for none; why it +cannot_answer+, nil where it can; the
      # +save+ memory it ended with; and the +screen+ it ended on.
      Outcome = Data.define(:pace, :difference, :pass, :cannot_answer, :save, :screen)

      # A checked run that keeps each cartridge built once a Ractor, whatever number of plays and
      # tests use it, and keeps where its difference from the model was found.
      module NotesDifference
        attr_reader :difference, :differing_pass

        def build(program)
          built = (Ractor.current[:vblank_console_cartridges] ||= {}.compare_by_identity)
          @built_for = program
          @rom = (built[program] ||= {})[self.class] ||= super
        end

        private

        def moments_difference(interpreted)
          super.tap do |found|
            next unless found

            @difference = found
            @differing_pass = first_differing_pass(interpreted)
          end
        end

        def further_difference(program, before) = super.tap { |found| @difference ||= found }

        def first_differing_pass(interpreted)
          count = [interpreted.size, moments.size].min
          at = (0...count).find do |place|
            self.class.first_difference([interpreted[place]], [moments[place]], uncompared: @uncompared)
          end
          (at || count) + 1
        end
      end

      # Why the console's build does not make the game, once #build has found that it does not.
      attr_reader :unbuilt_reason

      # +player_class+ is the console's checked player, +program+ the game built as that console, and
      # +save+ the save memory the cartridge powers on with, nil for a new one.
      def initialize(player_class, program, save)
        @player_class = player_class
        @program = program
        @save = save || IR::SaveImage.new
      end

      # The cartridge built, or nil where the console's build does not make the game.
      def build
        BuildChecks.refuse_unmade!(@program)
        new_player.build(@program)
      rescue IR::Backends::NotMadeYet => e
        unbuilt("#{Console.described(@program.console).title} build does not make yet: #{e.part}")
      rescue Minitest::Skip => e
        unbuilt(e.message)
      end

      # The cartridge played from power-on with +presses+, the buttons of each pass after the first,
      # sent as +pace+ says the passes take.
      def play(presses, pace)
        script = pace.buttons_by_screen_frame(presses)
        return @outcome if @outcome && script == @script && presses.size == @passes

        @script = script
        @passes = presses.size
        @outcome = outcome_of(new_player.input_each_frame { |frame| script[frame - 1] || [] }, pace)
      end

      private

      def unbuilt(reason)
        @unbuilt_reason = reason
        nil
      end

      # A player holding a copy of the save, so that every try powers on the same.
      def new_player = @player_class.new(save: @save.dup).extend(NotesDifference)

      def outcome_of(player, pace)
        cannot_answer = stopped = nil
        begin
          player.run(@program, frames: @passes)
        rescue Minitest::Skip => e
          cannot_answer = e.message
        rescue Minitest::Assertion => e
          stopped = e.message
        end
        Outcome.new(pace: pace_taken(player, pace), difference: player.difference || stopped, pass: player.differing_pass,
                    cannot_answer: cannot_answer, save: player.save, screen: player.screen)
      end

      # The frames each pass took on +player+'s cartridge. Frames spent setting up move only the
      # count of frames since power-on, so a game that does not read it keeps what +told+ says.
      def pace_taken(player, told)
        counts_setting_up = IR::Frames.counts_from_power_on?(@program)
        PassPace.new(took: (1..@passes).map { |pass| player.frames_took(pass) },
                     setting_up: counts_setting_up ? player.setting_up_counted : told.setting_up)
      end
    end
  end
end
